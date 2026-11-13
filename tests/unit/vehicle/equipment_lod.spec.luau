--!nonstrict
return function(t)
	local lod = t.load("shared/Logic/EquipmentLod")
	local config = t.load("shared/Config/Equipment").Detail
	t.test("긴 함선의 뱃머리 바로 앞은 중심 거리와 관계없이 가까운 외형이다", function()
		t.expect(lod.surfaceDistance({ 0, 0, -1005 }, { 100, 40, 2000 })).toBe(5)
		t.expect(lod.surfaceDistance({ 53, 24, 0 }, { 100, 40, 2000 })).toBe(5)
		t.expect(lod.surfaceDistance({ 0, 0, 0 }, { 100, 40, 2000 })).toBe(0)
	end)
	t.test(
		"100대 모두 간략 외형을 예약한 뒤 가까운 순으로 상세 외형을 올려 합산 상한을 지킨다",
		function()
			local candidates = {}
			for i = 1, 100 do
				table.insert(candidates, { Key = i, Index = i, Distance = i * 10, Parts = 301, CoarseParts = 7 })
			end
			local selected = lod.select(candidates, config)
			local count = 0
			for i, mode in selected do
				count += if mode == "Detail" then 301 else 7
				t.expect(i <= 100).toBe(true)
			end
			t.expect(count <= config.MaxLiveParts).toBe(true)
			t.expect(selected[1]).toBe("Detail")
			t.expect(selected[100]).toBe("Coarse")
			t.expect(#candidates).toBe(100)
			for i = 1, 100 do
				t.expect(selected[i] ~= nil).toBe(true)
			end
		end
	)
	t.test(
		"거리 전환은 이력 구간을 유지하고 큰 파트 선택은 상한/순서가 안정적이다",
		function()
			local c = {
				Key = 1,
				Index = 1,
				Distance = (config.EnterDistance + config.ExitDistance) / 2,
				Parts = 3,
				CoarseParts = 2,
			}
			t.expect(lod.select({ c }, config)[1]).toBe("Coarse")
			c.Active = "Detail"
			t.expect(lod.select({ c }, config)[1]).toBe("Detail")
			local parts = {
				{ Key = "small", Index = 1, Volume = 1 },
				{ Key = "big", Index = 2, Volume = 5 },
				{
					Key = "tie",
					Index = 3,
					Volume = 5,
				},
			}
			t.expect(lod.largest(parts, 1)).toEqual({ big = true })
		end
	)
end
