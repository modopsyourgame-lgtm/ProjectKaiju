--!nonstrict
-- 포탑과 포신이 한 메시로 붙은 부품 나누기(D-389, docs/BARREL_SPLIT.md): 의심 검사(MergedBarrel)와 등록 규칙(SplitBarrel)을 시험한다.
-- 자르기(Blender)는 `lune run scripts/split_barrel --selftest` 가 시험한다(Blender 가 있는 컴퓨터).
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local MergedBarrel = require("../../../tools/vehicle/lib/MergedBarrel")
local SplitBarrel = require("../../../tools/equipment/lib/SplitBarrel")

return function(t)
	local expect = t.expect
	local preparation = t.load("shared/Config/EquipmentMeshyPreparation")
	local rigConfig = t.load("shared/Config/EquipmentRig")
	local corrections = t.load("shared/Config/EquipmentCorrections")
	local merged = rigConfig.Barrel.Merged
	local attribute = rigConfig.PartAttribute
	local settings = {
		PartAttribute = attribute,
		MinRatio = merged.MinRatio,
		MaxRatio = merged.MaxRatio,
		MinHullFraction = merged.MinHullFraction,
		MinHeightFraction = merged.MinHeightFraction,
		HullVolumeFraction = merged.HullVolumeFraction,
	}

	t.describe("등록 대상(BTR-80·LAV-25)", function()
		t.test("합쳐진 부품이 실제 외형 모델에 MeshPart 로 하나씩 있다", function()
			local count = 0
			for model, entry in preparation.BarrelSplit do
				count += 1
				local root =
					rb.deserializeModel(fs.readFile("assets/equipment/" .. entry.Group .. "/" .. model .. ".rbxm"))[1]
				local found = 0
				for _, part in root:GetDescendants() do
					if part:IsA("BasePart") and part:GetAttribute(attribute) == entry.Part then
						found += 1
						expect(part.ClassName).toBe("MeshPart")
					end
				end
				expect(found).toBe(1)
			end
			expect(count).toBe(2)
		end)

		t.test("의심 검사가 BTR-80(p006)·LAV-25(p002)의 합쳐진 포탑을 찾는다", function()
			for model, entry in preparation.BarrelSplit do
				local correction = corrections[model]
				local result = MergedBarrel.scan(
					"assets/equipment/" .. entry.Group .. "/" .. model .. ".rbxm",
					correction and correction.Yaw or 0,
					correction and correction.Roll or 0,
					correction and correction.Pitch or 0,
					settings
				)
				local ids = {}
				for _, suspect in result.Suspects do
					ids[suspect.PartId] = true
				end
				expect(ids[entry.Part]).toBe(true)
			end
		end)
	end)

	-- 가짜 모델: 차체 p001(4x2x10) + 포탑 계열 부품
	local function model(parts)
		local root = rb.Instance.new("Model")
		local function add(id, size, position)
			local part = rb.Instance.new("Part")
			part.Size = rb.Vector3.new(size[1], size[2], size[3])
			part.CFrame = rb.CFrame.new(position[1], position[2], position[3])
			part:SetAttribute(attribute, id)
			part.Parent = root
		end
		add("p001", { 4, 2, 10 }, { 0, 0, 0 })
		for _, item in parts do
			add(item.Id, item.Size, item.Position)
		end
		return root
	end
	local function scan(root, yaw)
		-- MergedBarrel.scan 은 파일 경로를 받으므로 가짜 모델은 직렬화해 임시 파일로 읽는다
		local path = "build/_barrel_split_test.rbxm"
		fs.writeDir("build")
		fs.writeFile(path, rb.serializeModel({ root }))
		local result = MergedBarrel.scan(path, yaw or 0, 0, 0, settings)
		fs.removeFile(path)
		return result
	end

	t.describe("의심 검사(가짜 모델)", function()
		t.test("포탑에 포신이 붙은 한 부품(위쪽, 앞으로 길다)은 의심", function()
			local result = scan(model({ { Id = "p002", Size = { 2.5, 1.5, 5 }, Position = { 0, 1.8, -1.5 } } }))
			expect(#result.Suspects).toBe(1)
			expect(result.Suspects[1].PartId).toBe("p002")
		end)
		t.test("둥근 포탑과 가는 포신이 따로 있으면 의심하지 않는다", function()
			local result = scan(model({
				{ Id = "p002", Size = { 2.5, 1.5, 2.5 }, Position = { 0, 1.8, 0 } },
				{ Id = "p003", Size = { 0.3, 0.3, 4 }, Position = { 0, 1.8, -3 } },
			}))
			expect(#result.Suspects).toBe(0)
		end)
		t.test("차체 높이 아래쪽의 긴 부품(바퀴·궤도 덮개)은 의심하지 않는다", function()
			local result = scan(model({ { Id = "p002", Size = { 1, 1, 5 }, Position = { 2.5, -0.8, 0 } } }))
			expect(#result.Suspects).toBe(0)
		end)
		t.test("방향 보정(Yaw 180)을 반영해 앞뒤를 정한다(길이는 같다)", function()
			local result = scan(model({ { Id = "p002", Size = { 2.5, 1.5, 5 }, Position = { 0, 1.8, 1.5 } } }), 180)
			expect(#result.Suspects).toBe(1)
		end)
	end)

	t.describe("등록 규칙(가짜 모델)", function()
		local function original()
			local root = rb.Instance.new("Model")
			root:SetAttribute("EquipmentPartCount", 2)
			local hull = rb.Instance.new("MeshPart")
			hull.Size = rb.Vector3.new(4, 2, 10)
			hull:SetAttribute(attribute, "p001")
			hull.Parent = root
			local turret = rb.Instance.new("MeshPart")
			turret.Size = rb.Vector3.new(3, 2, 6)
			turret.CFrame = rb.CFrame.new(0, 2, 3)
			turret:SetAttribute(attribute, "p003")
			turret.Parent = root
			return root
		end
		local report = {
			Pieces = {
				Turret = { Offset = { 0, 0, -1.5 }, Size = { 3, 2, 3 } },
				Barrel = { Offset = { 0, 0.5, 2 }, Size = { 0.4, 0.4, 2.5 } },
			},
		}
		local function uploaded(turretSize, barrelSize)
			return {
				Turret = { Size = rb.Vector3.new(table.unpack(turretSize)) },
				Barrel = { Size = rb.Vector3.new(table.unpack(barrelSize)) },
			}
		end
		local options = {
			PartAttribute = attribute,
			StudioYaw = preparation.StudioYaw,
			SizeTolerance = preparation.BarrelSplitSizeTolerance,
			CopyMesh = function(destination)
				destination:SetAttribute("Meshed", true)
			end,
		}

		t.test(
			"원래 부품은 Turret_1(같은 ID), 포신은 새 ID 로 나뉘고 부품 수가 하나 늘어난다",
			function()
				local root = original()
				local newId = SplitBarrel.apply(root, "p003", uploaded({ 3, 2, 3 }, { 0.4, 0.4, 2.5 }), report, options)
				expect(newId).toBe("p004")
				local byId = {}
				for _, part in root:GetDescendants() do
					if part:IsA("BasePart") then
						byId[part:GetAttribute(attribute)] = part
					end
				end
				expect(byId.p003.Name).toBe("Turret_1")
				expect(byId.p004.Name).toBe("Barrel_1")
				expect(byId.p001.Name).never.toBe("Turret_1")
				expect(root:GetAttribute("EquipmentPartCount")).toBe(3)
				expect(byId.p003:GetAttribute("Meshed")).toBe(true)
				-- 위치: 원래 부품 기준 오프셋, 크기: 올린 메시 크기
				expect(byId.p003.CFrame.Position.Z).toBeNear(1.5)
				expect(byId.p004.CFrame.Position.Y).toBeNear(2.5)
				expect(byId.p004.CFrame.Position.Z).toBeNear(5)
				expect(byId.p004.Size.Z).toBeNear(2.5)
				-- Studio 가 GLB 를 StudioYaw(180도) 돌려 가져오므로 되돌려서 원래 방향(앞 -Z)이 된다 → 조각의 Look 이 +Z
				expect(byId.p004.CFrame.LookVector.Z).toBeNear(1)
			end
		)

		t.test("올린 메시 크기가 보고와 다르면 등록하지 않는다", function()
			local root = original()
			local ok, message =
				pcall(SplitBarrel.apply, root, "p003", uploaded({ 3, 2, 3 }, { 0.4, 0.4, 5 }), report, options)
			expect(ok).toBe(false)
			expect(tostring(message):find("크기", 1, true) ~= nil).toBe(true)
			expect(root:GetAttribute("EquipmentPartCount")).toBe(2) -- 아무것도 바뀌지 않는다
		end)

		t.test("자르기 보고에 조각이 없으면(자르지 않음·애매) 등록하지 않는다", function()
			local ok = pcall(
				SplitBarrel.apply,
				original(),
				"p003",
				uploaded({ 3, 2, 3 }, { 0.4, 0.4, 2.5 }),
				{ Status = "애매" },
				options
			)
			expect(ok).toBe(false)
		end)
	end)

	t.describe("발사관 분리 등록(통짜 메시, applyScaled)", function()
		local function original()
			local root = rb.Instance.new("Model")
			root:SetAttribute("EquipmentPartCount", 1)
			local body = rb.Instance.new("MeshPart")
			body.Size = rb.Vector3.new(6, 8, 18)
			body.CFrame = rb.CFrame.new(0, 4, 0)
			body:SetAttribute(attribute, "p001")
			body.Parent = root
			return root
		end
		-- 보고: 원본 GLB 단위(배율 20 = 6 / 0.3)
		local report = {
			Size = { 0.3, 0.4, 0.9 },
			Pieces = {
				Body = { Offset = { 0, -0.05, 0.02 }, Size = { 0.3, 0.3, 0.88 } },
				Launcher = { Offset = { 0, 0.13, -0.09 }, Size = { 0.3, 0.14, 0.78 } },
			},
		}
		local options = {
			PartAttribute = attribute,
			SizeTolerance = preparation.BarrelSplitSizeTolerance,
			Names = { "Body", "Launcher" },
			CopyMesh = function(destination)
				destination:SetAttribute("Meshed", true)
			end,
		}
		local function uploaded(k)
			return {
				Body = { Size = rb.Vector3.new(0.3 * k, 0.3 * k, 0.88 * k) },
				Launcher = { Size = rb.Vector3.new(0.3 * k, 0.14 * k, 0.78 * k) },
			}
		end

		t.test(
			"차체는 원래 ID 를 지키고 발사관은 새 ID, 크기·위치는 원래 부품 크기에 맞춘 한 배율",
			function()
				local root = original()
				local newId = SplitBarrel.applyScaled(root, "p001", uploaded(1), report, options)
				expect(newId).toBe("p002")
				local byId = {}
				for _, part in root:GetDescendants() do
					if part:IsA("BasePart") then
						byId[part:GetAttribute(attribute)] = part
					end
				end
				expect(byId.p001.Name).toBe("Body_1")
				expect(byId.p002.Name).toBe("Launcher_1")
				expect(root:GetAttribute("EquipmentPartCount")).toBe(2)
				expect(byId.p002.Size.Z).toBeNear(0.78 * 20, 1e-3)
				expect(byId.p002.CFrame.Position.Y).toBeNear(4 + 0.13 * 20, 1e-3)
				expect(byId.p002.CFrame.Position.Z).toBeNear(-0.09 * 20, 1e-3)
				expect(byId.p001:GetAttribute("Meshed")).toBe(true)
			end
		)

		t.test("올린 메시의 크기 단위가 달라도(배율 무관) 비율이 같으면 등록한다", function()
			local root = original()
			expect(SplitBarrel.applyScaled(root, "p001", uploaded(100), report, options)).toBe("p002")
		end)

		t.test(
			"올린 메시 비율이 보고와 다르거나 원래 부품과 보고의 배율이 축마다 다르면 등록하지 않는다",
			function()
				local wrong = uploaded(1)
				wrong.Launcher.Size = rb.Vector3.new(0.3, 0.3, 0.78)
				expect(pcall(SplitBarrel.applyScaled, original(), "p001", wrong, report, options)).toBe(false)
				local skewed = table.clone(report)
				skewed.Size = { 0.3, 0.2, 0.9 }
				expect(pcall(SplitBarrel.applyScaled, original(), "p001", uploaded(1), skewed, options)).toBe(false)
			end
		)
	end)
end
