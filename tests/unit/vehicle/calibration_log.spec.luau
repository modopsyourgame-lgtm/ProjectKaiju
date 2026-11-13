--!nonstrict
local serde = require("@lune/serde")
return function(t)
	local parser = t.load("shared/Logic/CalibrationLog")
	local settings = t.load("shared/Config/Debug").DevTools.Calibration
	local models = { Eq_Tank_03 = true }
	local function decode(text)
		return serde.decode("json", text)
	end
	local function line(second, id, yaw, scale)
		return string.format(
			'2026-11-13T03:30:%02d.121Z,0,0,6,Info [FLog::CreatorOutput] [CALIB] %s {"Yaw":%d,"Scale":%.3f}',
			second,
			id,
			yaw,
			scale
		)
	end
	t.test("세 축 정수 저장과 수평 전용 과거 로그가 호환된다", function()
		local old = parser.parse(line(30, "Eq_Tank_03", 90, 1), models, settings, decode)
		t.expect(old.Roll).toBe(0)
		t.expect(old.Pitch).toBe(0)
		local function parse(y, r, p)
			return parser.parse(
				"[CALIB] Eq_Tank_03 " .. serde.encode("json", { Yaw = y, Roll = r, Pitch = p, Scale = 1 }),
				models,
				settings,
				decode
			)
		end
		local value = parse(359, 5, 180)
		t.expect(value.Yaw).toBe(359)
		t.expect(value.Roll).toBe(5)
		t.expect(value.Pitch).toBe(180)
		for _, angles in { { 360, 0, 0 }, { 0, -1, 0 }, { 0, 0, 1.5 }, { 0, false, 0 }, { "90", 0, 0 } } do
			t.expect(parse(table.unpack(angles))).toBeNil()
		end
	end)
	t.test("모델 ID가 등록된 최신 Studio Output 보정만 가져온다", function()
		local records = {}
		parser.latest(line(25, "Eq_Tank_03", 90, 1.1), models, settings, decode, records, "A")
		parser.latest(line(30, "Eq_Tank_02", 180, 1), models, settings, decode, records, "B")
		parser.latest(line(24, "Eq_Tank_03", 0, 1), models, settings, decode, records, "C")
		parser.latest(line(30, "Eq_Tank_03", 270, 1.2), models, settings, decode, records, "B")
		t.expect(records.Eq_Tank_03.Record.Yaw).toBe(270)
		t.expect(records.Eq_Tank_02).toBeNil()
		t.expect(parser.parse(line(30, "Eq_Tank_03", 45, 1), models, settings, decode).Yaw).toBe(45)
		t.expect(parser.parse(line(30, "Eq_Tank_03", 0, 5), models, settings, decode)).toBeNil()
		t.expect(
			parser.parse(
				'[CALIB] Eq_Tank_03 {"Yaw":0,"Scale":1,"Seats":{"SeatDriver":[1,2,3]}}',
				models,
				settings,
				decode
			).Seats.SeatDriver[3]
		).toBe(3)
	end)
end
