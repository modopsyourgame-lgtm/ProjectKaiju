--!nonstrict
-- 괴수 몸 구조 템플릿과 Blender 절단 결과(D-384): Config.KaijuTemplates 의 구역 규칙·Data/KaijuDesign.Template 분류·Data/KaijuPieces(절단 결과)가 서로 맞는지 본다.
-- 확인하는 것: 구역 이름이 조각 이름 규칙(Logic/KaijuRig)을 따른다 · 범위가 올바르다 · 모든 괴수 외형이 템플릿 하나에 분류되어 있고 절단 결과가 있다 ·
--   템플릿에 맞춰 잘린 괴수는 그 몸 구조에 필요한 조각(머리·목·다리·날개·꼬리)이 모두 있고 부모 조각이 존재한다 · 조각 삼각형이 상한 이하다 · 애매한 분류는 목록에 있다.
-- 확인하지 못하는 것: 절단 모양이 자연스러운가(Studio·렌더로 사람이 본다).
return function(t)
	local Templates = t.load("shared/Config/KaijuTemplates")
	local Design = t.load("shared/Data/KaijuDesign")
	local Pieces = t.load("shared/Data/KaijuPieces")
	local CutOverrides = t.load("shared/Data/KaijuCutOverrides")
	local Rig = t.load("shared/Logic/KaijuRig")
	local Segmentation = t.load("shared/Config/KaijuAbilities").Segmentation
	local expect = t.expect

	local function validPieceName(name)
		if name == "Body" then
			return true
		end
		return (Rig.segment(name)) ~= nil
	end

	local function setOf(list)
		local set = {}
		for _, item in list do
			set[item] = true
		end
		return set
	end

	t.describe("Config.KaijuTemplates: 구역 규칙", function()
		t.test("템플릿마다 한글 이름이 있고 Other 는 구역이 없다", function()
			for name in Templates.Templates do
				expect(type(Templates.Labels[name])).toBe("string")
			end
			for name in Templates.Labels do
				expect(Templates.Templates[name]).never.toBeNil()
			end
			expect(#Templates.Templates.Other.Zones).toBe(0)
			for _, name in { "Quadruped", "Biped", "Serpent", "Flyer" } do
				expect(#Templates.Templates[name].Zones > 0).toBe(true)
			end
		end)

		t.test(
			"모든 구역 이름은 {side}·{n} 을 채우면 조각 이름 규칙(Logic/KaijuRig)에 맞는다",
			function()
				for templateName, template in Templates.Templates do
					local seen = {}
					for _, zone in template.Zones do
						expect(seen[zone.Name]).toBeNil() -- 이름 중복 없음
						seen[zone.Name] = true
						local variants = {}
						local count = if zone.Split then #zone.Split.Edges + 1 else 1
						for n = 1, count do
							for _, side in { "L", "R" } do
								table.insert(variants, (zone.Name:gsub("{side}", side):gsub("{n}", tostring(n))))
							end
						end
						for _, variant in variants do
							expect(validPieceName(variant)).toBe(true)
							expect(variant:find("{", 1, true)).toBeNil()
						end
						expect(zone.Name:find("{n}", 1, true) ~= nil).toBe(zone.Split ~= nil) -- {n} 은 Split 과 함께만
					end
					expect(templateName).never.toBeNil()
				end
			end
		)

		t.test("T·H·S 범위는 0 <= 시작 < 끝 <= 1, Split 경계는 오름차순이다", function()
			for _, template in Templates.Templates do
				for _, zone in template.Zones do
					for _, axis in { "T", "H", "S" } do
						local range = zone[axis]
						if range ~= nil then
							expect(#range).toBe(2)
							expect(range[1] >= 0 and range[1] < range[2] and range[2] <= 1).toBe(true)
						end
					end
					if zone.Split ~= nil then
						expect(table.find({ "T", "H", "S" }, zone.Split.Axis) ~= nil).toBe(true)
						local previous = 0
						for _, edge in zone.Split.Edges do
							expect(edge > previous and edge < 1).toBe(true)
							previous = edge
						end
					end
				end
			end
		end)

		t.test(
			"무릎·날개 바깥(_2) 구역은 부모 구역(_2 없는 이름)이 같은 템플릿에 있다",
			function()
				for _, template in Templates.Templates do
					local names = {}
					for _, zone in template.Zones do
						names[zone.Name] = true
					end
					for name in names do
						local parent = name:match("^(.*)_2$")
						if parent ~= nil and parent:match("^%a+_{side}%d+$") then
							expect(names[parent]).toBe(true)
						end
					end
				end
			end
		)
	end)

	t.describe("괴수 외형 분류와 절단 결과", function()
		t.test("모든 괴수 외형이 템플릿 하나에 분류되어 있다", function()
			local count = 0
			for id, row in Design do
				expect(Templates.Templates[row.Template]).never.toBeNil()
				expect(Pieces[row.Asset]).never.toBeNil()
				if row.Texture ~= nil then
					expect(Pieces[row.Texture]).never.toBeNil()
				end
				expect(id).never.toBeNil()
				count += 1
			end
			expect(count).toBe(14)
		end)

		t.test("현재 분류: 사족 5 · 뱀형 2 · 비행형 2 · 기타 5 (이족은 아직 없다)", function()
			local tally = {}
			for _, row in Design do
				tally[row.Template] = (tally[row.Template] or 0) + 1
			end
			expect(tally.Quadruped).toBe(5)
			expect(tally.Serpent).toBe(2)
			expect(tally.Flyer).toBe(2)
			expect(tally.Other).toBe(5)
			expect(tally.Biped).toBeNil()
		end)

		t.test(
			"템플릿으로 자른 괴수: 모든 조각 이름이 규칙에 맞고 삼각형이 상한 이하다",
			function()
				for _, row in Design do
					for _, assetId in { row.Asset, row.Texture } do
						local info = Pieces[assetId]
						expect(info.Template).toBe(row.Template)
						expect(info.Cut).toBe(row.Template ~= "Other")
						expect(info.MaxTriangles > 0 and info.MaxTriangles <= Segmentation.MaxTriangles).toBe(true)
						if info.Cut then
							for _, name in info.Pieces do
								expect(validPieceName(name)).toBe(true)
							end
							expect(#info.Review).toBe(0) -- 잘린 조각에는 미지정이 없다
						end
					end
				end
			end
		)

		t.test(
			"몸 구조마다 필요한 조각이 있다(사족: 머리·목·네 다리·꼬리, 뱀형: 머리·턱·목·꼬리 사슬, 비행형: 머리·날개 4·꼬리)",
			function()
				local required = {
					Quadruped = { "Body", "Head", "Neck", "Leg_L1", "Leg_R1", "Leg_L2", "Leg_R2", "Tail_1" },
					Serpent = { "Body", "Head", "Jaw", "Neck", "Tail_1", "Tail_2", "Tail_3" },
					Flyer = { "Body", "Head", "Wing_L1", "Wing_R1", "Wing_L1_2", "Wing_R1_2", "Tail_1" },
				}
				for _, row in Design do
					local needs = required[row.Template]
					if needs ~= nil then
						for _, assetId in { row.Asset, row.Texture } do
							local have = setOf(Pieces[assetId].Pieces)
							for _, name in needs do
								expect(have[name]).toBe(true)
							end
						end
					end
				end
			end
		)

		t.test(
			"잘린 조각의 부모 조각이 모두 있다(머리 → 목, 턱 → 머리, 무릎 아래 → 다리, 꼬리 마디 → 앞 마디)",
			function()
				for _, row in Design do
					if row.Template ~= "Other" then
						local have = setOf(Pieces[row.Asset].Pieces)
						for name in have do
							local parent = Rig.parentName(name)
							if parent ~= nil then
								expect(have[parent]).toBe(true)
							end
						end
					end
				end
			end
		)

		t.test("분류가 애매한 괴수는 이유와 함께 목록에 있다(추측하지 않는다)", function()
			local count = 0
			for assetId, reason in Templates.Ambiguous do
				expect(Pieces[assetId]).never.toBeNil()
				expect(type(reason) == "string" and #reason > 0).toBe(true)
				count += 1
			end
			expect(count >= 2).toBe(true)
			expect(Templates.Ambiguous.Bio_Mimic_T1).never.toBeNil()
			expect(Templates.Ambiguous.Mech_Land_T1).never.toBeNil()
		end)

		t.test(
			"절단 비율 변경(Data/KaijuCutOverrides)은 실제 괴수 GLB 와 그 템플릿에 있는 구역만 가리킨다",
			function()
				for glbId, cuts in CutOverrides do
					expect(Pieces[glbId]).never.toBeNil()
					local zones = {}
					for _, zone in Templates.Templates[Pieces[glbId].Template].Zones do
						zones[zone.Name] = true
					end
					for _, cut in cuts do
						expect(zones[cut.Zone]).toBe(true)
					end
				end
			end
		)
	end)
end
