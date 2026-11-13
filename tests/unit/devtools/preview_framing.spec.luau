--!nonstrict
return function(t)
	local framing = t.load("shared/DevTools/PreviewFraming")
	local cfg = t.load("shared/Config/Debug").DevTools.Calibration.Tour
	t.test(
		"검토 회전 간격으로 좌우 어느 방향에서도 한 바퀴를 보고 원래 각도로 돌아온다",
		function()
			local rotation = t.load("shared/Logic/EquipmentRotation")
			for _, direction in { -1, 1 } do
				local angle, seen = 0, { [0] = true }
				for _ = 1, 360 / cfg.ReviewTurnDegrees - 1 do
					angle = rotation.advance(angle, direction * cfg.ReviewTurnDegrees)
					t.expect(seen[angle]).toBeNil()
					seen[angle] = true
				end
				t.expect(rotation.advance(angle, direction * cfg.ReviewTurnDegrees)).toBe(0)
			end
		end
	)
	t.test("함선과 소총의 전체 외형이 가로·세로 화면의 보정 UI 아래에 들어온다", function()
		for _, radius in { 2, 240 } do
			for _, viewport in { { 800, 360 }, { 390, 844 }, { 1920, 1080 } } do
				local width, height = table.unpack(viewport)
				local hud = 220
				local points = {}
				for _, x in { -radius, radius } do
					for _, y in { -radius / 2, radius / 2 } do
						for _, z in { -radius, radius } do
							table.insert(points, { x, y, z })
						end
					end
				end
				local distance, rise = framing.fit(points, 70, width, height, hud, cfg)
				local tangent = math.tan(math.rad(35))
				for _, point in points do
					local depth = distance - point[3]
					local vertical = (point[2] - rise) / (depth * tangent)
					t.expect(vertical <= 1 - 2 * hud / height).toBe(true)
					t.expect(vertical >= -1).toBe(true)
					t.expect(math.abs(point[1]) / (depth * tangent) <= width / height).toBe(true)
				end
			end
		end
	end)
end
