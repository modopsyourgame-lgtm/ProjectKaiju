--!nonstrict
-- 6c단계 스캐폴딩 정합 시험(설계자 작성, 통과 중·읽기 전용): 항공 차량의 Config·Data·Assets·Names·Net·Strings·Ui·순수 모듈 시그니처가 서로 맞는지 본다.
-- 구현자는 이 스펙을 깨지 않는다(값은 자기 구역만 조정, 키 추가·삭제는 요청). 계약: docs/stages/stage-6c.md §3·§4·§5.
return function(t)
	local Names = t.load("shared/Names")
	local Aircraft = t.load("shared/Config/Aircraft")
	local Vehicle = t.load("shared/Config/Vehicle")
	local VehicleWeapons = t.load("shared/Config/VehicleWeapons")
	local Projectile = t.load("shared/Config/Projectile")
	local Combat = t.load("shared/Config/Combat")
	local Net = t.load("shared/Config/Net")
	local Strings = t.load("shared/Config/Strings")
	local Ui = t.load("shared/Config/Ui")
	local Hud = t.load("shared/Config/Hud")
	local Debug = t.load("shared/Config/Debug")
	local MapCfg = t.load("shared/Config/Map")
	local VehicleData = t.load("shared/Data/Vehicles")
	local WeaponData = t.load("shared/Data/VehicleWeapons")
	local AssetsVehicles = table.clone(t.load("shared/Assets/Vehicles"))
	for id, spec in t.load("shared/Config/MilitaryVehiclePlaceholders") do
		AssetsVehicles[id] = spec
	end
	local AircraftDrive = t.load("shared/Logic/AircraftDrive")
	local AircraftCheck = t.load("shared/Logic/AircraftCheck")
	local AircraftCrash = t.load("shared/Logic/AircraftCrash")
	local AircraftHudState = t.load("shared/Logic/AircraftHudState")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")

	local function isPositive(value)
		return type(value) == "number" and value == value and value > 0 and value < math.huge
	end

	local function isNonNegative(value)
		return type(value) == "number" and value == value and value >= 0 and value < math.huge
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

	local function airVehicles()
		local list = {}
		for _, id in VehicleData.List do
			if VehicleData.Info[id].Class == "Air" then
				table.insert(list, id)
			end
		end
		return list
	end

	local AIR_WEAPONS = {
		Names.VehicleWeapon.AutoCannon,
		Names.VehicleWeapon.AirMissile,
		Names.VehicleWeapon.RocketPod,
		Names.VehicleWeapon.ChainGun,
	}

	t.describe("6c Data/Vehicles · Data/VehicleWeapons", function()
		t.test("항공기에만 FlightModel 이 있고 폭격기만 Oversized다", function()
			t.expect(#airVehicles()).toBe(4)
			for _, id in VehicleData.List do
				local info = VehicleData.Info[id]
				if info.Class == "Air" then
					t.expect(info.FlightModel == "FixedWing" or info.FlightModel == "Rotary").toBe(true)
					t.expect(AircraftDrive.Model[info.FlightModel]).toBe(info.FlightModel)
					t.expect(info.Size).toBe(if id == Names.Item.Mil_Bomber_T1 then "Oversized" else "Normal")
				else
					t.expect(info.FlightModel).toBeNil()
				end
			end
			t.expect(VehicleData.Info[Names.Item.Mil_Fighter_T1].FlightModel).toBe("FixedWing")
			t.expect(VehicleData.Info[Names.Item.Mil_Heli_T1].FlightModel).toBe("Rotary")
		end)

		t.test(
			"항공기 무기 슬롯은 2개(전투기: 기관포·미사일, 헬기: 로켓 포드·기관포)이고 모두 고정 무기(Turret = false)다",
			function()
				local fighter = VehicleData.Info[Names.Item.Mil_Fighter_T1]
				local heli = VehicleData.Info[Names.Item.Mil_Heli_T1]
				t.expect(fighter.Weapons[1]).toEqual({ Slot = 1, WeaponId = Names.VehicleWeapon.AutoCannon })
				t.expect(fighter.Weapons[2]).toEqual({ Slot = 2, WeaponId = Names.VehicleWeapon.AirMissile })
				t.expect(heli.Weapons[1]).toEqual({ Slot = 1, WeaponId = Names.VehicleWeapon.RocketPod })
				t.expect(heli.Weapons[2]).toEqual({ Slot = 2, WeaponId = Names.VehicleWeapon.ChainGun })
				t.expect(fighter.TurretPart).toBeNil()
				t.expect(heli.TurretPart).toBeNil()
				for _, id in AIR_WEAPONS do
					t.expect(WeaponData.Info[id].Turret).toBe(false)
					t.expect(WeaponData.Info[id].Kind).toBe("Heavy") -- 항공 무장도 중화기(사양: 건물 파괴 9단계)
				end
			end
		)

		t.test(
			"항공 무기 ID 는 일반 명사 + Tier 이고 Names·Config·Strings·Data 에 모두 있다",
			function()
				for _, id in AIR_WEAPONS do
					t.expect(string.match(id, "^VWpn_%a+_T%d+$") ~= nil).toBe(true)
					t.expect(WeaponData.Info[id] ~= nil).toBe(true)
					t.expect(VehicleWeapons[id] ~= nil).toBe(true)
					t.expect(type(Strings.VehicleWeapon.Names[id])).toBe("string")
					t.expect(Projectile.BalanceTarget.HitRatio[id] ~= nil).toBe(true)
				end
			end
		)

		t.test(
			"Config.Vehicle: 항공 소환이 켜져 있고(함선은 7a 가 켰다) 항공기 내구도는 있되 Drive 표는 없다",
			function()
				t.expect(Vehicle.Summon.EnabledClasses.Air).toBe(true)
				t.expect(Vehicle.Summon.EnabledClasses.Ship).toBe(true) -- 7a 가 켰다(6c 에서는 false)
				for _, id in airVehicles() do
					t.expect(isPositive(Vehicle.Stats[id].MaxHealth)).toBe(true)
					t.expect(Vehicle.Stats[id].Drive).toBeNil() -- 지상 Drive 점검 경로가 항공을 건너뛰게
				end
			end
		)
	end)

	t.describe("Config.Aircraft", function()
		t.test("Stats 는 항공기 전부에 있고 기종 모델에 맞는 키가 모두 양수다", function()
			local expected = airVehicles()
			table.sort(expected)
			t.expect(keysOf(Aircraft.Stats)).toEqual(expected)
			local common =
				{ "MaxSpeed", "Acceleration", "Deceleration", "TurnRate", "BankAngle", "GroundContactHeight" }
			local fixed = {
				"MinFlightSpeed",
				"TakeoffSpeed",
				"GroundFriction",
				"Brake",
				"PitchRate",
				"PitchUpLimit",
				"PitchDownLimit",
				"AutoLevelRate",
				"RollRate",
				"GroundTurnRate",
				"GroundTurnFullSpeedRatio",
				"TakeoffPitchLimit",
			}
			local rotary =
				{ "ReverseRatio", "ClimbSpeed", "DescendSpeed", "VerticalAcceleration", "TiltAngle", "AttitudeRate" }
			for _, id in airVehicles() do
				local stats = Aircraft.Stats[id]
				local model = VehicleData.Info[id].FlightModel
				for _, key in common do
					t.expect(isPositive(stats[key])).toBe(true)
				end
				for _, key in if model == "FixedWing" then fixed else rotary do
					t.expect(isPositive(stats[key])).toBe(true)
				end
			end
		end)

		t.test(
			"전투기: 최저 비행 속도 < 이륙 속도 < 최고 속도, 기수 한계·선회 기울임은 90도 미만이다",
			function()
				local s = Aircraft.Stats[Names.Item.Mil_Fighter_T1]
				t.expect(s.MinFlightSpeed < s.TakeoffSpeed and s.TakeoffSpeed < s.MaxSpeed).toBe(true)
				t.expect(s.PitchUpLimit < 90 and s.PitchDownLimit < 90 and s.BankAngle < 90).toBe(true)
				t.expect(s.TakeoffPitchLimit <= s.PitchUpLimit).toBe(true)
				t.expect(s.Brake >= s.Deceleration and s.Deceleration >= s.GroundFriction).toBe(true)
			end
		)

		t.test(
			"헬기: 후진 비율 ≤ 1, 하강 속도는 충돌 안전 수직 손실보다 작다(정상 착륙은 피해 없음)",
			function()
				local s = Aircraft.Stats[Names.Item.Mil_Heli_T1]
				t.expect(s.ReverseRatio <= 1).toBe(true)
				t.expect(s.DescendSpeed < Aircraft.Crash.SafeVerticalLoss).toBe(true)
				t.expect(s.TiltAngle < 90 and s.BankAngle < 90).toBe(true)
			end
		)

		t.test(
			"고도·경계: 최고 고도는 가장 높은 건물(360)을 넘고 서버 여유·가장자리 값이 앞뒤가 맞다",
			function()
				t.expect(Aircraft.Altitude.MaxHeight > 360).toBe(true)
				t.expect(isPositive(Aircraft.Altitude.MaxMargin) and isPositive(Aircraft.Altitude.WarnMargin))
					.toBe(true)
				t.expect(Aircraft.Altitude.WarnMargin < Aircraft.Altitude.MaxHeight).toBe(true)
				t.expect(Aircraft.Altitude.MinHeight < 0).toBe(true) -- 수면(GroundY - WaterDrop)·해저 위로 날 수 있다
				t.expect(Aircraft.Altitude.MinHeight <= -MapCfg.WaterDrop).toBe(true)
				t.expect(isPositive(Aircraft.Bounds.EdgeMargin) and isPositive(Aircraft.Bounds.ServerMargin)).toBe(true)
				t.expect(Aircraft.Bounds.EdgeMargin < MapCfg.Size / 2).toBe(true)
				t.expect(isPositive(Aircraft.Bounds.EdgeBrake)).toBe(true)
				-- 가장자리 감속 곡선: 진입 순간 속도가 튀지 않으려면 EdgeMargin 안에서 최고 속도에서 멈출 수 있어야 한다
				local topSpeed = 0
				for _, id in airVehicles() do
					topSpeed = math.max(topSpeed, Aircraft.Stats[id].MaxSpeed)
				end
				t.expect(2 * Aircraft.Bounds.EdgeBrake * Aircraft.Bounds.EdgeMargin >= topSpeed * topSpeed).toBe(true)
			end
		)

		-- D-377 2단계 높이 지형: 고도 한계(MaxHeight·MinHeight)는 지형이 아니라 GroundY 고정 기준면(datum)에서 잰다. 그래서 한계가 지형 위로 날 수 있게 앞뒤가 맞아야 한다.
		t.test(
			"높이 지형: 최고 고도는 최고봉·가장 높은 도시 건물 지붕을 PeakMargin 이상 넘고, 하한은 수면 아래 해저 위로 날 수 있게 음수다",
			function()
				local heights = MapCfg.Heights
				local top = 0
				for _, range in heights.Ranges do
					top = math.max(top, range.Max)
				end
				t.expect(top > 300).toBe(true) -- 최고봉은 평지 기준 서버 점검 한도(60)를 훨씬 넘는 규모다(지상 차량 점검이 GroundAt 을 써야 하는 이유)
				t.expect(Aircraft.Altitude.MaxHeight - top >= heights.PeakMargin).toBe(true)
				-- 도시 평탄지(Heights.Cities) 위의 가장 높은 건물: 평탄지 높이 + 최대 층수 × 층 높이
				local cityTop = 0
				for _, elevation in heights.Cities do
					cityTop = math.max(cityTop, elevation)
				end
				local tallest = MapCfg.Cities.FloorHeight * MapCfg.Cities.Kinds.CityHigh.FloorsMax
				t.expect(Aircraft.Altitude.MaxHeight - (cityTop + tallest) >= heights.PeakMargin).toBe(true)
				-- 하한은 땅속 한계가 아니다: 육지 지면은 0 이상(GroundY 위)이고 산 속은 물리 충돌이 막는다. MinHeight 는 기준면 아래로 빠지는(월드 밑) 악용만 막는다
				t.expect(Aircraft.Altitude.MinHeight < 0).toBe(true)
				t.expect(Aircraft.Altitude.MinHeight <= -MapCfg.WaterDrop).toBe(true)
			end
		)

		t.test(
			"서버 점검: 허용 오차 > 1, 간격 × 위반 횟수 ≥ 1초, 낙하 속도는 전투기 최대 급강하보다 크다",
			function()
				local c = Aircraft.Check
				t.expect(c.SpeedTolerance > 1).toBe(true)
				t.expect(c.CheckInterval * c.ViolationTicks >= 1).toBe(true)
				t.expect(isPositive(c.StallAllowanceSeconds) and isPositive(c.ForcedLockSeconds)).toBe(true)
				t.expect(type(c.StopOnViolation)).toBe("boolean")
				local fighter = Aircraft.Stats[Names.Item.Mil_Fighter_T1]
				t.expect(c.FallSpeed >= fighter.MaxSpeed * math.sin(math.rad(fighter.PitchDownLimit))).toBe(true)
			end
		)

		t.test(
			"충돌: 양수 값·안전 한도·반복 쿨다운, 전투기 파괴에는 한도를 넘는 합 75 이상이면 충분하다",
			function()
				local c = Aircraft.Crash
				t.expect(type(c.Enabled)).toBe("boolean")
				t.expect(type(c.Source)).toBe("string")
				for _, key in { "AllowanceFactor", "DamagePerSpeed", "RepeatCooldown" } do
					t.expect(isPositive(c[key])).toBe(true)
				end
				t.expect(isNonNegative(c.SafeHorizontalLoss) and isNonNegative(c.SafeVerticalLoss)).toBe(true)
				t.expect(c.DamagePerSpeed * 75 >= Vehicle.Stats[Names.Item.Mil_Fighter_T1].MaxHealth).toBe(true)
				t.expect(c.DamagePerSpeed * 1000 <= Combat.MaxDamagePerRequest * 10).toBe(true) -- 속도 손실 1000 이 한 번에 들어와도 applyDamage 상한의 10배를 넘지 않는 정도의 값
				t.expect(Vehicle.DamageMultiplier.Environment).toBe(1.0) -- 충돌 피해(Environment)는 배율 없이 들어간다
			end
		)

		t.test(
			"입력 키: 모두 서로 다르고 표시 이름 표에 있으며 슬롯 키는 3개다(3 = 공중 표적 유도탄, D-400. Space 하차 대신 Exit 키)",
			function()
				local keys = Aircraft.Client.Keys
				local seen = {}
				for _, name in
					{
						keys.Ascend,
						keys.Descend,
						keys.Exit,
						keys.CycleSlot,
						keys.Slot[1],
						keys.Slot[2],
						keys.Slot[3],
					}
				do
					t.expect(type(name)).toBe("string")
					t.expect(seen[name]).toBeNil()
					seen[name] = true
					t.expect(type(Strings.Aircraft.KeyNames[name])).toBe("string")
				end
				t.expect(#keys.Slot).toBe(3)
				t.expect(keys.Exit ~= Vehicle.Board.DriverKey).toBe(true)
				t.expect(type(Aircraft.Client.SinkJumpKeys)).toBe("boolean")
				t.expect(Aircraft.Client.SinkPriority >= 2000).toBe(true) -- 기본 조작 모듈(Medium 2000)보다 높게
				t.expect(type(Aircraft.Client.SinkActionName)).toBe("string")
				for _, key in
					{
						"VelocityMaxForce",
						"AlignMaxTorque",
						"AlignResponsiveness",
						"GroundProbeDistance",
						"HudRefreshInterval",
						"WaitForChildTimeout",
					}
				do
					t.expect(isPositive(Aircraft.Client[key])).toBe(true)
				end
				t.expect(isNonNegative(Aircraft.Client.InputDeadzone)).toBe(true)
				t.expect(
					Aircraft.Client.GroundProbeDistance > Aircraft.Stats[Names.Item.Mil_Fighter_T1].GroundContactHeight
				)
					.toBe(true)
			end
		)

		t.test("Debug.Aircraft 스위치가 있고 라이브 기본값은 꺼짐이다", function()
			t.expect(Debug.Aircraft.VerboseLog).toBe(false)
			t.expect(Debug.Aircraft.DisableCrashDamage).toBe(false)
		end)
	end)

	t.describe("6c 항공 무장 Config", function()
		t.test(
			"고정 무기의 조준 원뿔 값이 올바르고 감싸는 상자(Yaw/Pitch 한계)와 맞는다",
			function()
				for _, id in AIR_WEAPONS do
					local m = VehicleWeapons[id].Mount
					t.expect(m.ConeHalfAngle > 0 and m.ConeHalfAngle <= 90).toBe(true)
					t.expect(m.ConeAxisPitch >= -90 and m.ConeAxisPitch <= 90).toBe(true)
					-- 원뿔이 상자 안에 들어간다: 방위 ±반각, 고각 축 ± 반각
					t.expect(m.YawMin <= -m.ConeHalfAngle and m.YawMax >= m.ConeHalfAngle).toBe(true)
					t.expect(m.PitchMin <= m.ConeAxisPitch - m.ConeHalfAngle).toBe(true)
					t.expect(m.PitchMax >= m.ConeAxisPitch + m.ConeHalfAngle).toBe(true)
				end
				-- 포탑 무기(6b)에는 원뿔 키가 없다
				t.expect(VehicleWeapons[Names.VehicleWeapon.TankCannon].Mount.ConeHalfAngle).toBeNil()
				t.expect(VehicleWeapons[Names.VehicleWeapon.MissileLauncher].Mount.ConeHalfAngle).toBeNil()
			end
		)

		t.test(
			"항공 무기 탄속은 자기 기체 최고 속도의 1.5배 이상이다(앞으로 쏜 탄이 기체에 따라잡히지 않는다)",
			function()
				local function top(vehicleId)
					return Aircraft.Stats[vehicleId].MaxSpeed
				end
				for _, vehicleId in airVehicles() do
					for _, entry in VehicleData.Info[vehicleId].Weapons or {} do
						if WeaponData.Info[entry.WeaponId].Release == "Drop" then
							continue
						end
						local p = VehicleWeapons[entry.WeaponId].Projectile
						t.expect(p.Speed >= top(vehicleId) * 1.5).toBe(true)
						t.expect(p.Speed <= Projectile.Limits.MaxSpeed).toBe(true)
					end
				end
			end
		)

		t.test(
			"발사 호출 제한이 가장 빠른 무기(항공 포함)보다 크고, 발사자 투사체 상한이 전투기 동시 비행 수를 담는다",
			function()
				local fastest = 0
				for _, id in WeaponData.List do
					fastest = math.max(fastest, VehicleWeapons[id].RoundsPerMinute / 60)
				end
				local limit = Net.RateLimitOverrides["Vehicle.Fire"]
				t.expect(limit.PerSecond > fastest * (1 + Combat.FireIntervalTolerance)).toBe(true)
				-- 한 대가 모든 무기를 연사했을 때 동시에 날아가는 수 ≈ Σ 연사/초 × 수명 (전투기)
				local inFlight = 0
				for _, entry in VehicleData.Info[Names.Item.Mil_Fighter_T1].Weapons do
					local cfg = VehicleWeapons[entry.WeaponId]
					inFlight += (cfg.RoundsPerMinute / 60) * cfg.Projectile.Lifetime
				end
				t.expect(inFlight <= Projectile.Limits.MaxPerOwner).toBe(true)
			end
		)

		t.test(
			"마운트 위치가 에셋 몸체 앞쪽 근처이다(전투기·헬기 PivotOffset 앞이 음수)",
			function()
				for _, vehicleId in airVehicles() do
					local halfLength = AssetsVehicles[vehicleId].Size[3] / 2
					for _, entry in VehicleData.Info[vehicleId].Weapons or {} do
						if WeaponData.Info[entry.WeaponId].Release == "Drop" then
							continue
						end
						local pivot = VehicleWeapons[entry.WeaponId].Mount.PivotOffset
						t.expect(pivot[3] < 0).toBe(true)
						t.expect(math.abs(pivot[3]) <= halfLength + 1).toBe(true)
					end
				end
			end
		)
	end)

	t.describe("6c Assets · Strings · Ui", function()
		t.test(
			"항공기 에셋: 좌석 외 조종 방향 확인용 Part 박스만 더 있다(모양 추측 없음)",
			function()
				local function partKinds(id)
					local names = {}
					for _, part in AssetsVehicles[id].Parts do
						if part.Kind == "Part" then
							table.insert(names, part.Name)
						end
					end
					table.sort(names)
					return names
				end
				t.expect(partKinds(Names.Item.Mil_Fighter_T1)).toEqual({ "Tail", "Wing" })
				t.expect(partKinds(Names.Item.Mil_Heli_T1)).toEqual({ "Rotor", "TailBoom" })
			end
		)

		t.test("Strings.Aircraft 문자열 키가 모두 있다", function()
			local strings = Strings.Aircraft
			for _, key in
				{
					"Status",
					"StateGround",
					"StateAir",
					"CeilingWarning",
					"UpFixedWing",
					"DownFixedWing",
					"UpRotary",
					"DownRotary",
					"SwitchButton",
					"HintFixedWing",
					"HintRotary",
				}
			do
				t.expect(type(strings[key])).toBe("string")
			end
			t.expect(type(strings.KeyNames)).toBe("table")
			t.expect(select(2, string.gsub(strings.HintFixedWing, "%%s", ""))).toBe(5)
			t.expect(select(2, string.gsub(strings.HintRotary, "%%s", ""))).toBe(5)
			-- PC 전투기 키 안내 두 가지(전투기·폭격기 D-371)는 같은 자리(기수 2·하차·무기 2)를 쓴다
			t.expect(select(2, string.gsub(strings.HintFighterKeyboard, "%%s", ""))).toBe(5)
			t.expect(select(2, string.gsub(strings.HintBomberKeyboard, "%%s", ""))).toBe(5)
			t.expect(select(2, string.gsub(strings.Status, "%%d", ""))).toBe(2)
		end)

		t.test(
			"항공 HUD: 표시 순서는 6a 운전 HUD 41 이상·열기 버튼 43 미만, 터치 버튼은 Hud.MinButtonPx 이상이다",
			function()
				local ui = Ui.AircraftHud
				t.expect(ui.DisplayOrder >= Ui.VehicleHud.DisplayOrder).toBe(true)
				t.expect(ui.DisplayOrder < Ui.VehicleSummon.OpenButtonDisplayOrder).toBe(true)
				for _, key in { "UpDownButtonSize", "SwitchButtonSize" } do
					t.expect(ui[key][1] >= Hud.MinButtonPx and ui[key][2] >= Hud.MinButtonPx).toBe(true)
				end
				for _, key in { "StatusSize", "StateSize", "HintSize" } do
					t.expect(isPositive(ui[key][1]) and isPositive(ui[key][2])).toBe(true)
				end
				t.expect(ui.StatusOffsetY < 0).toBe(true)
			end
		)
	end)

	t.describe("6c 순수 모듈 시그니처(구현 전 스텁)", function()
		t.test("Logic/Aircraft* 공개 함수가 있다", function()
			hasFunctions(AircraftDrive, { "sanitizeInput", "forwardOf", "newState", "maxSpeed3D", "dynamics", "step" })
			hasFunctions(AircraftCheck, { "newCheck", "checkStep" })
			hasFunctions(AircraftCrash, { "newState", "step" })
			hasFunctions(AircraftHudState, { "compute", "layout" })
			hasFunctions(VehicleWeapon, { "clampFixed", "clamp", "cycleSlot" })
		end)

		t.test("결과 코드 표가 있다", function()
			t.expect(AircraftDrive.Model.FixedWing).toBe("FixedWing")
			t.expect(AircraftDrive.Model.Rotary).toBe("Rotary")
			for _, reason in { "Speed", "Altitude", "Bounds", "Invalid" } do
				t.expect(AircraftCheck.Reason[reason]).toBe(reason)
			end
		end)
	end)
end
