--!nonstrict
-- 포탑이 있는 모든 차량(전차·자주포·장갑차·미사일 차량·함선)의 포탑/포신 분리 시험(D-388).
-- 지정된 포탑마다 (1) 포탑 부품과 포신 부품이 서로 다른 부품이고 (2) 포신 부품이 외형 모델에 있고 (3) 포신이 앞(-Z)으로 길쭉해야 한다
--   (Config.EquipmentRig.Barrel.MinElongation). 판정 규칙은 tools/vehicle/lib/TurretAudit(도구 tools/vehicle/auditModels 와 같은 코드)이 가진다.
-- 아직 포탑을 지정하지 않은 차량은 포신 위치를 추측하지 않고 목록으로만 낸다(F8 "포탑 지정"으로 지정하면 자동으로 이 시험에 들어온다).
local rb = require("@lune/roblox")
local TurretAudit = require("../../../tools/vehicle/lib/TurretAudit")

return function(t)
	local expect = t.expect
	local roster = t.load("shared/Data/EquipmentRoster")
	local models = t.load("shared/Data/EquipmentModels")
	local rules = t.load("shared/Logic/Equipment")
	local autoYaw = t.load("shared/Data/EquipmentAutoYaw")
	local rigs = t.load("shared/Data/EquipmentRigs")
	local equipment = t.load("shared/Config/Equipment")
	local corrections = t.load("shared/Config/EquipmentCorrections")
	local rigConfig = t.load("shared/Config/EquipmentRig")
	local settings = { PartAttribute = rigConfig.PartAttribute, MinElongation = rigConfig.Barrel.MinElongation }

	local function rigOf(modelId)
		local saved = corrections[modelId]
		return if saved and saved.Rig then saved.Rig else rigConfig.Measured[modelId] or rigs[modelId]
	end

	local function audited()
		local result, undesignated, seen = {}, {}, {}
		for _, entry in roster do
			if not rigConfig.Groups[entry.Group] or table.find(rigConfig.NoTurret, entry.Id) then
				continue
			end
			local appearance = rules.appearance(roster, entry, function(candidate)
				return models[candidate.Id] == true
			end)
			local modelId = if appearance then appearance.Id else equipment.BaseAppearances[entry.Id]
			if modelId == nil or seen[modelId] then
				continue
			end
			seen[modelId] = true
			local correction = corrections[modelId]
			local yaw = if correction and correction.Yaw ~= nil then correction.Yaw else (autoYaw[modelId] or 0)
			local outcome = TurretAudit.check(
				"assets/equipment/" .. entry.Group .. "/" .. modelId .. ".rbxm",
				rigOf(modelId),
				yaw,
				correction and correction.Roll or 0,
				correction and correction.Pitch or 0,
				settings
			)
			outcome.Id = modelId
			if outcome.Status == "미지정" then
				table.insert(undesignated, modelId)
			else
				table.insert(result, outcome)
			end
		end
		table.sort(undesignated)
		return result, undesignated
	end

	t.describe("실제 외형 모델", function()
		t.test(
			"포탑이 지정된 모든 외형은 포탑·포신이 다른 부품이고 포신이 앞으로 길쭉하다",
			function()
				local checked = audited()
				print("포탑 지정 외형 " .. #checked .. "종")
				expect(#checked >= 15).toBe(true)
				local failures, review = {}, {}
				for _, outcome in checked do
					if table.find(rigConfig.Barrel.ReviewNeeded, outcome.Id) then
						table.insert(review, outcome.Id .. "(" .. outcome.Status .. ")")
					elseif outcome.Status ~= "정상" then
						table.insert(failures, outcome.Id .. ": " .. outcome.Status)
					end
				end
				print("눈으로 확인 필요(검사 제외): " .. table.concat(review, " "))
				if #failures > 0 then
					error(table.concat(failures, "\n"))
				end
			end
		)

		t.test(
			"지정되지 않은 외형 목록을 출력한다(보고용, 추측해서 채우지 않는다)",
			function()
				local _, undesignated = audited()
				print("포탑 미지정 " .. #undesignated .. "종: " .. table.concat(undesignated, " "))
			end
		)
	end)

	-- 가짜 모델로 판정 규칙 자체를 시험한다. 차체 p000(4x2x8), 포탑 p001(2x1x2, 위·가운데), 포신은 경우마다 다르다.
	local function model(barrel)
		local root = rb.Instance.new("Model")
		local function add(id, size, position)
			local part = rb.Instance.new("Part")
			part.Size = rb.Vector3.new(size[1], size[2], size[3])
			part.CFrame = rb.CFrame.new(position[1], position[2], position[3])
			part:SetAttribute("EquipmentPartId", id)
			part.Parent = root
		end
		add("p000", { 4, 2, 8 }, { 0, 0, 0 })
		add("p001", { 2, 1, 2 }, { 0, 1.5, 0.5 })
		if barrel then
			add("p002", barrel.Size, barrel.Position)
		end
		return root
	end
	local function check(root, groups, yaw)
		return TurretAudit.checkModel(root, { Groups = groups }, yaw or 0, 0, 0, settings).Status
	end
	local good = { { Turret = { "p001" }, Barrel = { "p002" } } }
	local long = { Size = { 0.3, 0.3, 4 }, Position = { 0, 1.5, -2.5 } } -- 앞(-Z)으로 뻗은 가는 포신

	t.describe("판정 규칙(가짜 모델)", function()
		t.test("앞으로 길쭉한 포신은 정상", function()
			expect(check(model(long), good)).toBe("정상")
		end)
		t.test("포탑과 포신이 같은 부품이면 겹침", function()
			expect(check(model(long), { { Turret = { "p001", "p002" }, Barrel = { "p002" } } })).toBe(
				"포탑과 부품 겹침"
			)
		end)
		t.test("포신 부품이 모델에 없으면 알려 준다", function()
			expect(check(model(long), { { Turret = { "p001" }, Barrel = { "p999" } } })).toBe(
				"포신 부품이 모델에 없음"
			)
		end)
		t.test("포신을 고르지 않았으면 포신 없음, 지정 자체가 없으면 미지정", function()
			expect(check(model(long), { { Turret = { "p001" }, Barrel = {} } })).toBe("포신 없음")
			expect(TurretAudit.checkModel(model(long), nil, 0, 0, 0, settings).Status).toBe("미지정")
		end)
		t.test("굵고 짧은 덩어리는 길쭉하지 않음", function()
			local stub = { Size = { 1, 1, 1.2 }, Position = { 0, 1.5, -1.5 } }
			expect(check(model(stub), good)).toBe("앞으로 길쭉하지 않음")
		end)
		t.test("포신 끝이 뒤쪽이면 알려 주고, 방향 보정(Yaw 180)을 하면 정상", function()
			local backward = { Size = { 0.3, 0.3, 4 }, Position = { 0, 1.5, 3.5 } }
			expect(check(model(backward), good)).toBe("포신 끝이 뒤쪽")
			expect(check(model(backward), good, 180)).toBe("정상")
		end)
		t.test("옆으로 길쭉한 포신(좌우 방향)은 앞으로 길쭉하지 않음", function()
			local sideways = { Size = { 4, 0.3, 0.3 }, Position = { 3, 1.5, 0.5 } }
			expect(check(model(sideways), good)).toBe("앞으로 길쭉하지 않음")
		end)
	end)

	t.test(
		"포탑 지정 대상에서 뺀 장비(NoTurret)는 장비 데이터에서 무장·포탑 부품이 실제로 없다",
		function()
			local ServiceWorld = require("../../support/ServiceWorld")
			local world =
				ServiceWorld.new({ services = {}, vehicle = true, config = { EquipmentDimensions = function() end } })
			local data = world.load("Shared/EquipmentData")
			local excluded = {}
			for _, id in rigConfig.NoTurret do
				excluded[id] = true
				local info = data.Vehicles.Info[id]
				expect(info ~= nil).toBe(true)
				expect(info.TurretPart).toBeNil()
				expect(info.Weapons == nil or #info.Weapons == 0).toBe(true)
			end
			-- 반대로, 포탑 그룹의 장비 중 무장이 없는 것은 모두 목록에 있다(빠뜨리면 지정할 수 없는 장비를 계속 지정하라고 한다)
			for _, entry in roster do
				if rigConfig.Groups[entry.Group] then
					local info = data.Vehicles.Info[entry.Id]
					if info.Weapons == nil or #info.Weapons == 0 then
						expect(excluded[entry.Id]).toBe(true)
					end
				end
			end
		end
	)
end
