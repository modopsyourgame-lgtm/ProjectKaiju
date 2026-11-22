--!nonstrict
-- D-403 정제소 외형(Assets/Build.Build_Refinery) 시험: 에셋 명세가 올바르고(원통 부품 Shape 포함), 모든 부품이 Config.Build.Structures.Refinery.Footprint 안에 있으며 지면 아래로 내려가지 않는다.
-- 외형 ID 칸 = Data/BuildKinds.Info.Refinery.AssetId(Meshy 모델이 오면 같은 ID 의 모델로 교체).
return function(t)
	local expect = t.expect
	local Assets = t.load("shared/Assets/Build")
	local AssetSpec = t.load("shared/Logic/AssetSpec")
	local BuildCfg = t.load("shared/Config/Build")
	local BuildKinds = t.load("shared/Data/BuildKinds")

	local spec = Assets.Build_Refinery
	local structure = BuildCfg.Structures.Refinery
	local footprint = structure.Footprint

	t.test("외형 ID 칸이 에셋 표에 있고 명세가 올바르다", function()
		expect(BuildKinds.Info.Refinery.AssetId).toBe("Build_Refinery")
		expect(spec).never.toBeNil()
		local ok, reason = AssetSpec.validate("Build_Refinery", spec)
		expect({ ok, reason }).toEqual({ true, nil })
	end)

	t.test("본관 상자 1 + 원통 부품 3(탱크 2·굴뚝 1)이고 부품 이름이 정해져 있다", function()
		expect(spec.Shape).toBe("Box")
		expect(#spec.Parts).toBe(3)
		local names = {}
		for _, part in spec.Parts do
			expect(part.Shape).toBe("Cylinder")
			expect(part.Kind).toBe("Part")
			names[part.Name] = true
		end
		expect(names).toEqual({ TankA = true, TankB = true, Chimney = true })
	end)

	t.test("모든 부품이 Footprint 안에 있고 바닥이 지면 아래로 내려가지 않는다", function()
		local pivot = structure.PivotHeight
		local bodyHalfY = spec.Size[2] / 2
		expect(bodyHalfY).toBe(pivot) -- 본관 바닥 = 지면
		expect(spec.Size[1] <= footprint.w and spec.Size[3] <= footprint.d).toBe(true)
		local highest = pivot + bodyHalfY
		for _, part in spec.Parts do
			local halfX, halfZ = part.Size[1] / 2, part.Size[3] / 2
			expect({ part.Name, math.abs(part.Offset[1]) + halfX <= footprint.w / 2 + 1e-9 }).toEqual({
				part.Name,
				true,
			})
			expect({ part.Name, math.abs(part.Offset[3]) + halfZ <= footprint.d / 2 + 1e-9 }).toEqual({
				part.Name,
				true,
			})
			local bottom = pivot + part.Offset[2] - part.Size[2] / 2
			local top = pivot + part.Offset[2] + part.Size[2] / 2
			expect({ part.Name, bottom >= -1e-9 }).toEqual({ part.Name, true })
			highest = math.max(highest, top)
		end
		expect(highest <= footprint.h + 1e-9).toBe(true)
	end)

	t.test(
		"AssetSpec: 잘못된 부품 Shape 는 거절한다(Part 가 아닌 부품·알 수 없는 모양)",
		function()
			local function withPart(part)
				return { Label = "x", Shape = "Box", Size = { 1, 1, 1 }, Parts = { part } }
			end
			expect(
				(
					AssetSpec.validate(
						"X_One",
						withPart({ Name = "P", Kind = "Part", Offset = { 0, 0, 0 }, Shape = "Cylinder" })
					)
				)
			).toBe(true)
			expect(
				(
					AssetSpec.validate(
						"X_Two",
						withPart({ Name = "P", Kind = "Part", Offset = { 0, 0, 0 }, Shape = "Sphere" })
					)
				)
			).toBe(false)
			expect(
				(
					AssetSpec.validate(
						"X_Three",
						withPart({ Name = "P", Kind = "Attachment", Offset = { 0, 0, 0 }, Shape = "Cylinder" })
					)
				)
			).toBe(false)
		end
	)
end
