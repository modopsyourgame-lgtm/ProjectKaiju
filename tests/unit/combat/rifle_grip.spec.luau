--!nonstrict
return function(t)
	local logic = t.load("shared/Logic/EquipmentGrip")
	local cfg = t.load("shared/Config/EquipmentGrip")
	t.test("총열과 개머리 단서로 방향을 정하고 오른손 손잡이만 자동 적용한다", function()
		local parts = {
			{ Name = "Stock", Lo = { -0.15, -0.2, -2 }, Hi = { 0.15, 0.2, -0.7 } },
			{ Name = "Barrel", Lo = { -0.05, 0.1, 0.5 }, Hi = { 0.05, 0.2, 2 } },
			{ Name = "Pistol Grip", Lo = { -0.1, -0.4, -0.4 }, Hi = { 0.1, -0.1, -0.1 } },
		}
		local r = logic.infer(parts, cfg)
		t.expect(r.Yaw).toBe(180)
		t.expect(r.Point[2] < 0).toBe(true)
		parts[3].Name = "Charging Handle"
		t.expect(logic.infer(parts, cfg).Point).toBeNil()
		parts[1].Lo[3], parts[1].Hi[3] = 0.7, 2
		t.expect(logic.infer(parts, cfg)).toBeNil()
	end)
	t.test("손잡이 로그는 정상화 좌표만 보존하고 NaN·과도한 위치를 거부한다", function()
		local parser = t.load("shared/Logic/CalibrationLog")
		local settings = t.load("shared/Config/Debug").DevTools.Calibration
		local function parse(point)
			return parser.parse("[CALIB] Eq_Rifle_02 {}", { Eq_Rifle_02 = true }, settings, function()
				return { Yaw = 180, Scale = 1, Grip = point }
			end)
		end
		t.expect(parse({ 0, 0.1, -0.2 }).Grip).toEqual({ 0, 0.1, -0.2 })
		t.expect(parse({ 0, 0 / 0, 0 })).toBeNil()
		t.expect(parse({ 0, 2, 0 })).toBeNil()
	end)
	t.test("손잡이 지점은 외형 회전·크기 변경 뒤에도 손의 원점에 맞는다", function()
		local World = require("../../support/ClientWorld")
		local w = World.new({
			controllers = {},
			overrides = function(world)
				return { Config = world.config }
			end,
		})
		local grip = w.loadShared("Util/EquipmentGrip")
		for _, yaw in { 0, 90, 180, 270 } do
			local point = grip.localPoint("Eq_Rifle_02", 3, yaw, { 0.05, 0.1, -0.25 })
			local apply =
				w.runSource([[return function(p) return (CFrame.new(-p)*CFrame.new(p)).Position.Magnitude end]])
			local errorMagnitude = apply(point)
			t.expect(errorMagnitude).toBeNear(0, 1e-6)
		end
		t.expect(w.errors[1]).toBeNil()
	end)
end
