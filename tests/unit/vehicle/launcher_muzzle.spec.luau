--!nonstrict
-- 미사일 발사 차량의 발사관 지정(D-391) 시험. 발사관 = 포신과 같은 방식으로 지정한 부품(Config.EquipmentCorrections[외형].Launcher 또는 기존 Config.FirePreparation.Visuals).
-- (1) 서버가 차체에 기록한 발사관 끝(EquipmentMuzzle)이 클라이언트 전개 동작(EquipmentDeployment.Apply(1))이 끝난 외형의 발사관 끝과 같다.
-- (2) 전개하면 발사관이 설정 각도(Pitch)만큼 위로 든다.
-- (3) 저장값(F8 [CALIB] → EquipmentCorrections)이 기존 고정 설정보다 먼저 쓰인다.
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local World = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local expect = t.expect
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local world = World.new({
		controllers = {},
		overrides = function(w)
			return { Config = w.config }
		end,
	})
	local Muzzle = world.loadShared("Util/EquipmentMuzzle")
	local Visual = world.loadShared("Util/EquipmentVisual")
	local Deployment = world.loadShared("Util/EquipmentDeployment")
	local Launcher = world.loadShared("Util/EquipmentLauncher")
	local config = world.config
	local partAttribute = config.EquipmentRig.PartAttribute

	local function loadTemplate(id)
		local model = rb.deserializeModel(fs.readFile("assets/equipment/Launcher/" .. id .. ".rbxm"))[1]
		local template = world.newInstance("Model")
		local low, high = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
		for _, source in model:GetDescendants() do
			if source:IsA("BasePart") then
				local part = world.newInstance("Part")
				part.Name = source.Name
				part.Transparency = source.Transparency
				part.Size = Vector3.new(source.Size.X, source.Size.Y, source.Size.Z)
				local rx, ry, rz = source.CFrame:ToOrientation()
				part.CFrame = CFrame.new(source.CFrame.Position.X, source.CFrame.Position.Y, source.CFrame.Position.Z)
					* CFrame.fromOrientation(rx, ry, rz)
				part:SetAttribute(partAttribute, source:GetAttribute(partAttribute))
				part.Parent = template
				for _, sx in { -1, 1 } do
					for _, sy in { -1, 1 } do
						for _, sz in { -1, 1 } do
							local p = source.CFrame:PointToWorldSpace(
								rb.Vector3.new(source.Size.X / 2 * sx, source.Size.Y / 2 * sy, source.Size.Z / 2 * sz)
							)
							low = { math.min(low[1], p.X), math.min(low[2], p.Y), math.min(low[3], p.Z) }
							high = { math.max(high[1], p.X), math.max(high[2], p.Y), math.max(high[3], p.Z) }
						end
					end
				end
			end
		end
		template.GetPivot = function()
			return CFrame.new(0, 0, 0)
		end
		template:SetAttribute("EquipmentSourceOrigin", CFrame.new(0, 0, 0))
		template:SetAttribute("EquipmentSourceSize", Vector3.new(high[1] - low[1], high[2] - low[2], high[3] - low[3]))
		return template
	end

	-- 서버 기록과 클라이언트 전개 결과를 비교한다. 돌려주는 값: { Error, Rise }
	local function compare(id, spec)
		local template = loadTemplate(id)
		local correction = config.EquipmentCorrections[id]
		local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else 0
		local length = 16
		local body = world.newInstance("Part")
		body.Size = Vector3.new(5, 3, length)
		body.CFrame = CFrame.new(100, 20, 50) * CFrame.Angles(0, math.rad(33), 0)
		local vehicle = world.newInstance("Model")
		body.Parent = vehicle
		vehicle.PrimaryPart = body
		Muzzle.apply(vehicle, template, id, "Launcher", length, yaw, 0, 0, nil)
		local tipAttr = vehicle:GetAttribute("EquipmentMuzzle")
		expect(tipAttr ~= nil).toBe(true)

		local pose = Visual.pose(template, length, yaw, 0, 0, -body.Size.Y / 2, nil)
		local skin = world.newInstance("Model")
		local rest, launcherParts = {}, {}
		for _, source in template:GetChildren() do
			local part = world.newInstance("Part")
			local offset, fit = pose.part(source)
			part.CFrame = body.CFrame * offset
			part.Size = source.Size * fit
			local partId = source:GetAttribute(partAttribute)
			part:SetAttribute(partAttribute, partId)
			part.Parent = skin
			local weld = world.newInstance("WeldConstraint")
			weld.Part0, weld.Part1 = body, part
			weld.Parent = part
			rest[part] = part.CFrame
			if table.find(spec.Launcher, partId) then
				table.insert(launcherParts, part)
			end
		end
		-- 휴식 자세에서 발사관 끝(서버 계산과 같은 규칙: 발사관 부품 경계 상자의 가장 앞(-Z) 점)
		local restTip
		for _, part in launcherParts do
			local frame = body.CFrame:ToObjectSpace(rest[part]) -- 차체 좌표(서버 계산과 같은 좌표)
			local function abs(v)
				return Vector3.new(math.abs(v.X), math.abs(v.Y), math.abs(v.Z))
			end
			local half = (
				abs(frame.RightVector) * part.Size.X
				+ abs(frame.UpVector) * part.Size.Y
				+ abs(frame.LookVector) * part.Size.Z
			) / 2
			local z = frame.Position.Z - half.Z
			if restTip == nil or z < restTip.Z then
				restTip = Vector3.new(frame.Position.X, frame.Position.Y, z)
			end
		end
		local rig = Deployment.attach(skin, body, id)
		expect(rig ~= nil).toBe(true)
		rig:Apply(1)
		local first = launcherParts[1]
		local motor = first:FindFirstChild("LauncherDeployment")
		local deployed = body.CFrame * motor.C0 * motor.C1:Inverse()
		local delta = deployed * rest[first]:Inverse()
		local visualTip = delta:PointToWorldSpace(body.CFrame:PointToWorldSpace(restTip))
		local serverTip = body.CFrame:PointToWorldSpace(tipAttr)
		local rise = deployed.Position.Y - rest[first].Position.Y
		rig:Destroy()
		return { Error = (serverTip - visualTip).Magnitude, Rise = rise }
	end

	t.test(
		"서버 발사관 끝이 전개된 외형의 발사관 끝과 같다(기존 설정: S-400 Eq_Launcher_10)",
		function()
			local result = compare("Eq_Launcher_10", config.FirePreparation.Visuals.Eq_Launcher_10)
			expect(result.Error <= config.EquipmentRig.Muzzle.MaxTipError).toBe(true)
			expect(result.Rise > 0).toBe(true)
		end
	)

	t.test(
		"F8 저장값(발사관 부품·경사 전개)도 같은 규칙으로 계산된다(Eq_Launcher_06 p002 로 대신 시험)",
		function()
			config.EquipmentCorrections.Eq_Launcher_06 = table.clone(config.EquipmentCorrections.Eq_Launcher_06)
			config.EquipmentCorrections.Eq_Launcher_06.Launcher = { "p002" }
			config.EquipmentCorrections.Eq_Launcher_06.LauncherPitch = config.FirePreparation.AngledPitch
			local spec = Launcher.spec("Eq_Launcher_06")
			expect(spec.Launcher[1]).toBe("p002")
			expect(spec.Pitch).toBe(config.FirePreparation.AngledPitch)
			local result = compare("Eq_Launcher_06", spec)
			expect(result.Error <= config.EquipmentRig.Muzzle.MaxTipError).toBe(true)
			config.EquipmentCorrections.Eq_Launcher_06.Launcher = nil
			expect(Launcher.spec("Eq_Launcher_06")).toBeNil()
		end
	)

	t.test("전개 각도는 수직 발사대 90도·경사 발사대 45도다", function()
		expect(Launcher.pitchFor("Eq_Launcher_10")).toBe(config.FirePreparation.VerticalPitch)
		expect(Launcher.pitchFor("Eq_Launcher_01")).toBe(config.FirePreparation.AngledPitch)
	end)
end
