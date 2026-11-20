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
	-- D-390: 저장 기록이 '사라지는' 문제 — 모든 세션·모든 로그 종류를 읽고, 버려진/거부된 저장을 보이게 한다.
	t.test("Studio·플레이어 로그는 모두 읽고 크래시 핸들러·다른 로그는 뺀다", function()
		local studio = "0.748.0.7481526_20261120T092614Z_Studio_5B12D_last.log"
		local player = "0.748.0.7481526_20261119T003423Z_Player_32974_last.log"
		t.expect(parser.fileStamp(studio)).toBe("20261120T092614Z")
		t.expect(parser.fileStamp(player)).toBe("20261119T003423Z")
		t.expect(parser.fileStamp("0.748.0.7481526_20261119T003424Z_Player_5F05A_CrashHandler_last.log")).toBeNil()
		t.expect(parser.fileStamp("README.txt")).toBeNil()
		t.expect(parser.isRecent(studio, "20261120T000000Z")).toBe(true)
		t.expect(parser.isRecent(player, "20261120T000000Z")).toBe(false) -- 기간 밖
		t.expect(parser.isRecent(player, "20261101T000000Z")).toBe(true)
	end)
	t.test("여러 파일(세션)에서 모델마다 가장 최근 저장이 이긴다", function()
		local latest = {}
		parser.latest(line(10, "Eq_Tank_03", 90, 1), models, settings, decode, latest, "a_Studio.log")
		parser.latest(line(20, "Eq_Tank_03", 180, 1), models, settings, decode, latest, "b_Player.log")
		parser.latest(line(5, "Eq_Tank_03", 270, 1), models, settings, decode, latest, "c_Studio.log") -- 더 오래된 기록
		t.expect(latest.Eq_Tank_03.Record.Yaw).toBe(180)
		t.expect(latest.Eq_Tank_03.File).toBe("b_Player.log")
	end)
	t.test("형식이 틀려 버려진 저장과 저장 거부 기록을 센다", function()
		local text = table.concat({
			line(1, "Eq_Tank_03", 90, 1),
			line(2, "Eq_Tank_03", 0, 5), -- 배율이 범위 밖 → 버려짐
			"2026-11-13T03:30:03.121Z,0,0,6,Info [FLog::CreatorOutput] [CALIB-SKIP] Eq_Tank_03 첫 번째 포탑의 포신을 지정하세요",
			"2026-11-13T03:30:04.121Z,0,0,6,Info [FLog::CreatorOutput] 관계없는 줄",
		}, "\n")
		local result = parser.scan(text, models, settings, decode)
		t.expect(result.Accepted).toBe(1)
		t.expect(#result.Rejected).toBe(1)
		t.expect(result.Rejected[1].Id).toBe("Eq_Tank_03")
		t.expect(#result.Skipped).toBe(1)
		t.expect(result.Skipped[1].Reason:find("포신", 1, true) ~= nil).toBe(true)
	end)
	t.test("F8 저장 문구는 저장됨/저장 안 됨과 거부 로그 줄을 분명히 낸다", function()
		local saved = parser.savedMessage("Eq_Tank_05", { Rig = { Groups = { {}, {} } } })
		t.expect(saved:find("저장됨: Eq_Tank_05", 1, true) ~= nil).toBe(true)
		t.expect(saved:find("포탑 2개", 1, true) ~= nil).toBe(true)
		t.expect(parser.savedMessage("Eq_Tank_05", {}):find("포탑 0개", 1, true) ~= nil).toBe(true)
		t.expect(parser.refusedMessage("이유")).toBe("저장 안 됨: 이유")
		local skip = parser.skipLine("Eq_Ship_11", "이유")
		t.expect(skip).toBe("[CALIB-SKIP] Eq_Ship_11 이유")
		-- 거부 줄은 scan 이 거부로 읽는다(저장으로 오인하지 않는다)
		local result = parser.scan(
			"2026-11-13T03:30:03.121Z,0,0,6,Info [FLog::CreatorOutput] " .. skip,
			{ Eq_Ship_11 = true },
			settings,
			decode
		)
		t.expect(result.Accepted).toBe(0)
		t.expect(#result.Skipped).toBe(1)
	end)

	t.test(
		"발사관 지정([CALIB] Launcher·LauncherPitch)을 읽고 형식이 틀리면 버린다(D-391)",
		function()
			local function parse(payload)
				return parser.parse("[CALIB] Eq_Tank_03 " .. serde.encode("json", payload), models, settings, decode)
			end
			local ok = parse({ Yaw = 0, Scale = 1, Launcher = { "p006", "p007" }, LauncherPitch = 45 })
			t.expect(ok.Launcher).toEqual({ "p006", "p007" })
			t.expect(ok.LauncherPitch).toBe(45)
			t.expect(parse({ Yaw = 0, Scale = 1 }).Launcher).toBeNil()
			t.expect(parse({ Yaw = 0, Scale = 1, Launcher = {}, LauncherPitch = 45 })).toBeNil()
			t.expect(parse({ Yaw = 0, Scale = 1, Launcher = { "abc" }, LauncherPitch = 45 })).toBeNil()
			t.expect(parse({ Yaw = 0, Scale = 1, Launcher = { "p001" } })).toBeNil() -- 전개 각도 없음
			t.expect(parse({ Yaw = 0, Scale = 1, Launcher = { "p001" }, LauncherPitch = 120 })).toBeNil()
		end
	)
end
