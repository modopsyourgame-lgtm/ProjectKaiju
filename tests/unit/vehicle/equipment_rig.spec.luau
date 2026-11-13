--!nonstrict
return function(t)
	local logic = t.load("shared/Logic/EquipmentRig")
	local cfg = t.load("shared/Config/EquipmentRig")
	local bounds = { Lo = { -5, -1, -5 }, Hi = { 5, 2, 5 } }
	local function sample()
		return {
			{ Id = "p001", Name = "Hull", Lo = { -5, -1, -5 }, Hi = { 5, 0.5, 5 } },
			{ Id = "p002", Name = "Turret", Lo = { -2, 0.5, -1 }, Hi = { 2, 2, 2 } },
			{ Id = "p003", Name = "Barrel", Lo = { -0.1, 1, -4.5 }, Hi = { 0.1, 1.2, -1.5 } },
		}
	end
	t.test("독립 포탑·포신은 서로 다른 회전 축으로 분류하고 차체는 제외한다", function()
		local result = logic.infer(sample(), bounds, cfg)
		t.expect(#result.Groups).toBe(1)
		t.expect(result.Groups[1].Turret).toEqual({ "p002" })
		t.expect(result.Groups[1].Barrel).toEqual({ "p003" })
		t.expect(result.Groups[1].PitchPivot[3]).toBe(-1.5)
	end)
	t.test(
		"측면 장식 봉·합쳐진 단일 메시·중복 포탑 후보는 자동 회전시키지 않는다",
		function()
			local parts = sample()
			parts[3].Lo[1] = 3
			parts[3].Hi[1] = 3.2
			t.expect(logic.infer(parts, bounds, cfg)).toBeNil()
			t.expect(logic.infer({ parts[1] }, bounds, cfg)).toBeNil()
			parts = sample()
			local other = table.clone(parts[2])
			other.Id = "p004"
			table.insert(parts, other)
			t.expect(logic.infer(parts, bounds, cfg)).toBeNil()
		end
	)
	t.test("저장된 독립 포탑 그룹은 중복 부품·비정상 회전 중심을 거부한다", function()
		local value = {
			Groups = {
				{
					Turret = { "p002" },
					Barrel = { "p003" },
					YawPivot = { 0, 0, 0 },
					PitchPivot = {
						0,
						0.1,
						-0.2,
					},
				},
			},
		}
		t.expect(logic.validate(value, cfg)).toBe(true)
		value.Groups[1].Barrel = { "p002" }
		t.expect(logic.validate(value, cfg)).toBe(false)
		value.Groups[1].Barrel = { "p003" }
		value.Groups[1].PitchPivot[1] = 0 / 0
		t.expect(logic.validate(value, cfg)).toBe(false)
		value.Groups[1].PitchPivot[1] = cfg.MaxPivotOffset + 1
		t.expect(logic.validate(value, cfg)).toBe(false)
	end)
	t.test("포탑 보정 로그도 모델별 마지막 저장값을 보존한다", function()
		local parser = t.load("shared/Logic/CalibrationLog")
		local serde = require("@lune/serde")
		local settings = t.load("shared/Config/Debug").DevTools.Calibration
		local raw = {
			Yaw = 90,
			Scale = 1,
			Rig = {
				Groups = {
					{ Turret = { "p002" }, Barrel = { "p003" }, YawPivot = { 0, 0, 0 }, PitchPivot = { 0, 0.1, -0.2 } },
				},
			},
		}
		local line = "[CALIB] Eq_Tank_03 " .. serde.encode("json", raw)
		local result = parser.parse(line, { Eq_Tank_03 = true }, settings, function(s)
			return serde.decode("json", s)
		end, function(r)
			return logic.validate(r, cfg)
		end)
		t.expect(result.Rig.Groups[1].Barrel[1]).toBe("p003")
		t.expect(parser.parse(line, { Eq_Tank_03 = true }, settings, function(s)
			return serde.decode("json", s)
		end)).toBeNil()
	end)
end
