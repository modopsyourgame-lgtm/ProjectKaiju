--!nonstrict
-- D-388 3단계: scripts/import_kaiju 가 Mech_Air(프리즘, 전자기 펄스) 모델의 Wing_* 조각을 Unassigned_Wing_* 로 바꾸는 것이 날개 관절·날갯짓을 막는지 확인한다.
-- 결론(실제 모델 파일로 확인): 그 "날개"는 날개가 아니다. 준비 단계(prepare_kaiju.py detect)가 비행형 크기(Size = Air)의 몸 옆으로 떨어진 덩어리를 위치만 보고 Wing_L/R 로 이름 붙였고,
--   실제 조각은 몸 높이의 절반쯤 되는 가는 막대(0.1 x 0.7 x 0.1, 한쪽(L)만 있고 T2 의 Wing_L2 는 크기 0)다. 날개 모양이 아니라서 Wing_* 로 등록하면 날개 관절·날갯짓이 이 막대를 흔들게 된다.
--   그래서 날개 관절 규칙(Logic/KaijuRig)이 알아보지 못하는 이름(Unassigned_Wing_*)으로 두는 것이 맞고, 이름을 바꾸지 않는다. 프리즘의 모션은 고리(Ring_n)가 받는다.
-- 이 시험은 (1) 그 판단의 근거(날개 모양 기준), (2) 진짜 날개(Bio_Air)는 같은 기준을 통과하고 날개 이름을 유지함, (3) Mech_Air 밖의 괴수 모델 이름은 등록 규칙의 영향을 받지 않음을 고정한다.
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

return function(t)
	local expect = t.expect
	local pieces = t.load("shared/Data/KaijuPieces")
	local designs = t.load("shared/Data/KaijuDesign")
	local Rig = t.load("shared/Logic/KaijuRig")

	local MIN_SECONDARY = 0.25 -- 날개 모양 기준: 가장 긴 변 다음으로 긴 변이 몸의 가장 긴 변의 25% 이상(납작한 면이 있어야 한다)

	local function sizes(id)
		local model = roblox.deserializeModel(fs.readFile("models/" .. id .. ".rbxm"))[1]
		local byName, longest = {}, 0
		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				local dims = { part.Size.X, part.Size.Y, part.Size.Z }
				table.sort(dims, function(a, b)
					return a > b
				end)
				byName[part.Name] = dims
			end
		end
		longest = byName.Body[1]
		return byName, longest
	end

	local emp = {}
	for _, design in designs do
		if design.Ability == "Emp" then
			emp[design.Texture or design.Asset] = true
		end
	end

	t.test("Mech_Air 의 Wing_* 조각은 날개 모양이 아니다(가는 막대·크기 0)", function()
		local checked = 0
		for id in emp do
			local byName, longest = sizes(id)
			for name, dims in byName do
				if name:match("^Unassigned_Wing_") then
					checked += 1
					expect(dims[2] / longest < MIN_SECONDARY).toBe(true)
				end
			end
		end
		expect(checked >= 2).toBe(true) -- T1 에 1개, T2 에 2개
	end)

	t.test(
		"날개 관절 규칙은 Unassigned_Wing_* 를 날개로 읽지 않고, 진짜 날개 이름(Wing_L1)은 읽는다",
		function()
			expect((Rig.segment("Unassigned_Wing_L1"))).toBeNil()
			expect((Rig.segment("Wing_L1"))).toBe("Wing")
			expect((Rig.segment("Ring_1"))).toBe("Ring") -- 프리즘은 고리가 모션을 받는다
		end
	)

	t.test("진짜 날개(Bio_Air)는 같은 기준을 통과하고 날개 이름을 유지한다", function()
		for _, id in { "Bio_Air_T1", "Bio_Air_T2" } do
			local byName, longest = sizes(id)
			local wings = 0
			for name, dims in byName do
				if (Rig.segment(name)) == "Wing" then
					wings += 1
					expect(dims[2] / longest >= MIN_SECONDARY).toBe(true)
				end
			end
			expect(wings >= 2).toBe(true)
		end
	end)

	t.test(
		"Mech_Air 밖의 괴수 모델은 조각 이름이 절단 결과(Data/KaijuPieces)와 그대로 같다",
		function()
			local others = 0
			for id, definition in pieces do
				if emp[id] then
					continue
				end
				others += 1
				local byName = sizes(id)
				local count = 0
				for name in byName do
					count += 1
					expect(table.find(definition.Pieces, name) ~= nil).toBe(true)
				end
				expect(count).toBe(#definition.Pieces)
			end
			expect(others).toBe(12)
		end
	)
end
