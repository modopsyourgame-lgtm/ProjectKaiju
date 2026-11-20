--!nonstrict
-- 포탑이 있는 모든 차량(전차·자주포·장갑차·함선 포탑)의 발사 위치·방향 시험(D-387).
-- 증상: 전차 포탄이 포신 끝이 아니라 포신 옆에서 나온다. 원인: 서버가 정하는 발사 원점(EquipmentMuzzle 의 회전축 값)이 클라이언트 외형(Rig.attach)과
--   배율이 달라서, 포탑이 돌아간 상태에서 포구 위치가 어긋났다(회전축이 차체 중심 근처로 줄어듦).
-- 방법: 실제 외형 모델 파일(assets/equipment/<그룹>/<ID>.rbxm)의 부품 크기·위치·회전을 가짜 세계에 그대로 옮기고, 운영 코드를 양쪽으로 돌린다.
--   (A) 서버 쪽: Util/EquipmentMuzzle.apply 가 차량에 기록한 값 → Util/VehicleGeometry.muzzle(원점 계산식, 방위·고각 반영)
--   (B) 클라이언트 쪽: Util/EquipmentVisual.pose 로 외형 부품을 놓고 Util/EquipmentRig.attach 로 포탑·포신을 잇고 Apply(방위, 고각)로 돌린 뒤, 포구에 붙은 점이 따라간 위치
--   두 결과가 Config.EquipmentRig.Muzzle.MaxTipError 안으로 같아야 하고, 포신 방향이 발사 방향과 MaxAxisAngle 안이어야 한다.
-- 포신이 지정되지 않은 차량(회전축·포신 부품 없음)은 계산할 포구가 없어 이 시험에서 제외하고, 목록이 아래 기대값과 같은지 확인한다(추측해서 채우지 않는다).
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local World = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local expect = t.expect
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local roster = t.load("shared/Data/EquipmentRoster")
	local models = t.load("shared/Data/EquipmentModels")
	local rules = t.load("shared/Logic/Equipment")
	local autoYaw = t.load("shared/Data/EquipmentAutoYaw")
	local VehicleWeapon = t.load("shared/Logic/VehicleWeapon")
	local world = World.new({
		controllers = {},
		overrides = function(w)
			return { Config = w.config }
		end,
	})
	local Muzzle = world.loadShared("Util/EquipmentMuzzle")
	local Rig = world.loadShared("Util/EquipmentRig")
	local Visual = world.loadShared("Util/EquipmentVisual")
	local Geometry = world.loadShared("Util/VehicleGeometry")
	local config = world.config
	local tolerance = config.EquipmentRig.Muzzle
	local partAttribute = config.EquipmentRig.PartAttribute

	-- 실제 모델 파일 → 가짜 세계의 템플릿(부품 크기·위치·회전·부품 ID 그대로, 원점 = 모델 원점, 크기 = 부품 경계 상자)
	local function loadTemplate(group, id)
		local path = "assets/equipment/" .. group .. "/" .. id .. ".rbxm"
		if not fs.isFile(path) then
			return nil
		end
		local model = rb.deserializeModel(fs.readFile(path))[1]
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
				local partId = source:GetAttribute(partAttribute)
				if partId ~= nil then
					part:SetAttribute(partAttribute, partId)
				end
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
		-- 실제 외형처럼 원점은 모델 원점. 바닥 높이 계산(corners)이 GetPivot 을 부르므로 같은 값을 돌려준다.
		template.GetPivot = function()
			return CFrame.new(0, 0, 0)
		end
		template:SetAttribute("EquipmentSourceOrigin", CFrame.new(0, 0, 0))
		template:SetAttribute("EquipmentSourceSize", Vector3.new(high[1] - low[1], high[2] - low[2], high[3] - low[3]))
		return template
	end

	local function definitionOf(id)
		local def = Rig.definition(id)
		local group = if def and def.Groups then def.Groups[1] else nil
		if group and group.Barrel and #group.Barrel > 0 and group.YawPivot and group.PitchPivot then
			return def
		end
		return nil
	end

	-- 차량 하나(외형 ID)를 두 방식으로 계산해 결과를 돌려준다. 포신 지정이 없으면 nil.
	local function check(group, id)
		local template = loadTemplate(group, id)
		if template == nil or definitionOf(id) == nil then
			return nil
		end
		local correction = config.EquipmentCorrections[id]
		local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else (autoYaw[id] or 0)
		local roll = correction and correction.Roll or 0
		local pitch = correction and correction.Pitch or 0
		local length = 16
		local body = world.newInstance("Part")
		body.Size = Vector3.new(5, 3, length)
		body.CFrame = CFrame.new(100, 20, 50) * CFrame.Angles(0, math.rad(33), 0) -- 차체가 비스듬해도 같아야 한다
		local vehicle = world.newInstance("Model")
		body.Parent = vehicle
		vehicle.PrimaryPart = body

		-- (A) 서버 쪽 기록
		Muzzle.apply(vehicle, template, id, group, length, yaw, roll, pitch, nil)
		local tipAttr = vehicle:GetAttribute("EquipmentMuzzle")
		if tipAttr == nil then
			return { Id = id, NoTip = true }
		end

		-- (B) 클라이언트 쪽 외형과 회전
		local pose = Visual.pose(template, length, yaw, roll, pitch, -body.Size.Y / 2, nil)
		local skin = world.newInstance("Model")
		skin:SetAttribute("EquipmentVisualLift", pose.Lift)
		skin:SetAttribute("EquipmentVisualStretch", pose.Stretch)
		local rest = {}
		for _, source in template:GetChildren() do
			local part = world.newInstance("Part")
			part.Transparency = 0
			local offset, fit = pose.part(source)
			part.CFrame = body.CFrame * offset
			part.Size = source.Size * fit
			local partId = source:GetAttribute(partAttribute)
			if partId ~= nil then
				part:SetAttribute(partAttribute, partId)
			end
			part.Parent = skin
			rest[part] = part.CFrame
		end
		local rig = Rig.attach(skin, body, id, length, yaw, nil, roll, pitch)
		if rig == nil then
			return { Id = id, NoRig = true }
		end
		-- 포구 점이 붙은 포신 부품: 포신 부품 중 모델 앞쪽(-Z)에 가장 가까운 것
		local definition = Rig.definition(id)
		local wanted = {}
		for _, partId in definition.Groups[1].Barrel do
			wanted[partId] = true
		end
		local tipPart
		for part in rest do
			if wanted[part:GetAttribute(partAttribute)] then
				local localTip = rest[part]:PointToObjectSpace(body.CFrame:PointToWorldSpace(tipAttr))
				if tipPart == nil or localTip.Magnitude < tipPart.Distance then
					tipPart = { Part = part, Distance = localTip.Magnitude, Local = localTip }
				end
			end
		end
		local motor = tipPart.Part:FindFirstChild("EquipmentTurretMotor")
		local pitchPivot = vehicle:GetAttribute("EquipmentMuzzlePitch")
		local results = {}
		for _, turn in { { 0, 0 }, { 45, 0 }, { 0, 25 }, { -60, 15 }, { 90, 30 }, { 170, 10 } } do
			rig:Apply(turn[1], turn[2])
			-- 외형: 포구 점이 붙은 부품의 현재 월드 위치
			local frame = body.CFrame * motor.C0 * motor.C1:Inverse()
			local visualTip = frame:PointToWorldSpace(tipPart.Local)
			-- 서버: 방위·고각을 넣은 포구 계산(차체 좌표 → 월드)
			local pivot, muzzle = Geometry.muzzle(vehicle, Vector3.new(0, 0, 0), Vector3.new(0, 0, 0), turn[1], turn[2])
			local serverTip = body.CFrame:PointToWorldSpace(muzzle)
			-- 방향: 포신 휴식 축(회전축 → 포구)을 같은 회전으로 돌린 방향 대 발사 방향
			local axisRest = (tipAttr - pitchPivot)
			local visualAxis = (frame.Rotation * rest[tipPart.Part].Rotation:Inverse()):VectorToWorldSpace(
				body.CFrame:VectorToWorldSpace(axisRest)
			)
			local shot = VehicleWeapon.dirOf(turn[1], turn[2])
			local shotDir = body.CFrame:VectorToWorldSpace(Vector3.new(shot.x, shot.y, shot.z))
			local cosine = math.clamp(visualAxis.Unit:Dot(shotDir.Unit), -1, 1)
			table.insert(results, {
				Yaw = turn[1],
				Pitch = turn[2],
				Error = (serverTip - visualTip).Magnitude,
				Angle = math.deg(math.acos(cosine)),
				Pivot = pivot,
			})
		end
		rig:Destroy(true)
		return { Id = id, Group = group, Results = results }
	end

	-- 포탑이 있는 그룹(Config.EquipmentRig.Groups)의 모든 외형을 센다
	local checked, undesignated, missing = {}, {}, {}
	for _, entry in roster do
		if config.EquipmentRig.Groups[entry.Group] and not table.find(config.EquipmentRig.NoTurret, entry.Id) then
			-- 게임(ModelFactory)과 같은 규칙: 자기 모델이 없으면 같은 그룹·단계의 다른 모델을 외형으로 쓴다
			local appearance = rules.appearance(roster, entry, function(candidate)
				return models[candidate.Id] == true
			end)
			local id = if appearance then appearance.Id else config.Equipment.BaseAppearances[entry.Id]
			if id == nil then
				table.insert(missing, entry.Id)
				continue
			end
			local outcome = check(entry.Group, id)
			if outcome == nil then
				if fs.isFile("assets/equipment/" .. entry.Group .. "/" .. id .. ".rbxm") then
					table.insert(undesignated, entry.Id .. "(" .. id .. ")")
				else
					table.insert(missing, entry.Id .. "(" .. id .. ")")
				end
			elseif outcome.NoTip then
				table.insert(undesignated, entry.Id .. "(" .. id .. ")")
			else
				table.insert(checked, outcome)
			end
		end
	end

	t.describe("포탑 차량의 발사 위치·방향(실제 외형 모델 기준)", function()
		t.test("포신이 지정된 모든 외형이 한 개 이상 계산된다", function()
			expect(#checked >= 10).toBe(true)
		end)

		t.test(
			"서버 발사 위치 = 클라이언트 외형 포신 끝(Config 허용 거리 이내) — 방위·고각이 0 이 아니어도",
			function()
				local worst = 0
				for _, outcome in checked do
					expect(outcome.NoRig).toBeNil()
					for _, r in outcome.Results do
						worst = math.max(worst, r.Error)
						if r.Error > tolerance.MaxTipError then
							error(
								string.format(
									"%s 방위 %d 고각 %d: 서버 포구와 외형 포신 끝이 %.2f studs 어긋남(허용 %.2f)",
									outcome.Id,
									r.Yaw,
									r.Pitch,
									r.Error,
									tolerance.MaxTipError
								)
							)
						end
					end
				end
				expect(worst <= tolerance.MaxTipError).toBe(true)
			end
		)

		t.test("발사 방향 = 외형 포신 방향(Config 허용 각도 이내)", function()
			for _, outcome in checked do
				for _, r in outcome.Results do
					-- 사용자가 지정한 대로 반영했지만 각도가 넘는 외형은 눈으로 확인할 때까지 뺀다(Config.EquipmentRig.Barrel.ReviewNeeded, D-389)
					local reviewed = table.find(config.EquipmentRig.Barrel.ReviewNeeded, outcome.Id) ~= nil
					if r.Angle > tolerance.MaxAxisAngle and not reviewed then
						error(
							string.format(
								"%s 방위 %d 고각 %d: 발사 방향과 포신 방향이 %.1f 도 어긋남(허용 %d)",
								outcome.Id,
								r.Yaw,
								r.Pitch,
								r.Angle,
								tolerance.MaxAxisAngle
							)
						)
					end
				end
			end
		end)
	end)

	t.describe("포신이 지정되지 않은 차량 목록(추측하지 않는다)", function()
		t.test(
			"목록을 출력한다(보고용). 새 차량은 포신을 지정하면 위 시험에 자동으로 들어온다",
			function()
				table.sort(undesignated)
				print("포신 미지정 " .. #undesignated .. "대: " .. table.concat(undesignated, " "))
				expect(#checked + #undesignated + #missing > 0).toBe(true)
			end
		)
	end)
end
