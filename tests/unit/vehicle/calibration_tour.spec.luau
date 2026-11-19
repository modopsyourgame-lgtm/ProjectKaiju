--!nonstrict
local fs = require("@lune/fs")
return function(t)
	local equipment = t.load("shared/Logic/Equipment")
	local roster = t.load("shared/Data/EquipmentRoster")
	local models = t.load("shared/Data/EquipmentModels")
	local auto = t.load("shared/Data/EquipmentAutoYaw")
	local corrections = t.load("shared/Config/EquipmentCorrections")
	local meshyTargets = t.load("shared/Data/EquipmentMeshyTargets")
	local appearances = {}
	for _, entry in roster do
		local model = equipment.appearance(roster, entry, function(candidate)
			return models[candidate.Id] == true
		end)
		appearances[entry.Id] = model and model.Id
	end

	t.test("순회 순서와 사용 장비가 문서의 직접 보정 목록과 같다", function()
		local docs = fs.readFile("docs/EQUIPMENT_ROSTER.md")
		local section = assert(docs:find("## 모델 단위 방향 보정", 1, true), "직접 보정 표 없음")
		local ids = {}
		local following = docs:find("\n## ", section + 1)
		local body = docs:sub(section, if following then following - 1 else #docs)
		for id in body:gmatch("| (Eq_[%w_]+) |") do
			if not meshyTargets[id] then
				table.insert(ids, id)
			end
		end
		local queue = equipment.calibrationQueue(roster, appearances, auto, corrections)
		local queued = {}
		for _, entry in queue do
			if not meshyTargets[entry.Model.Id] then
				table.insert(queued, entry.Model.Id)
			end
		end
		t.expect(queued).toEqual(ids)
		for _, row in queue do
			if row.Model.Id == "Eq_Apc_11" then
				t.expect(row.Uses).toEqual({ "LAV-25", "Stryker" })
			end
		end
	end)

	t.test("수동 저장된 모델과 자동 0도 모델은 직접 보정에서 제외한다", function()
		local rows = equipment.calibrationQueue(roster, appearances, auto, {
			Eq_Apc_11 = { Yaw = 0 },
		})
		for _, row in rows do
			t.expect(row.Model.Id == "Eq_Apc_11" or auto[row.Model.Id] ~= nil).toBe(false)
		end
	end)

	t.test("포탑 순회는 포신이 미지정된 실물 외형만 공용 모델당 한 번 보여 준다", function()
		local rigs = t.load("shared/Data/EquipmentRigs")
		local config = t.load("shared/Config/EquipmentRig")
		local vehicles = t.load("shared/Data/Vehicles").Info
		local calibrated = { Groups = { { Barrel = { "barrel" } } } }
		local function eligible(entry)
			return config.Groups[entry.Group] == true and vehicles[entry.Base].TurretPart ~= nil
		end
		local function definition(id)
			if id == "Eq_Apc_11" or id == "Eq_Tank_11" or id == "Eq_Launcher_01" then
				return { Groups = { { Barrel = {} } } }
			end
			return calibrated
		end
		local rows = equipment.turretCalibrationQueue(roster, appearances, eligible, definition)
		local ids = {}
		for _, row in rows do
			table.insert(ids, row.Model.Id)
			t.expect(rigs[row.Model.Id].Size ~= nil).toBe(true)
			if row.Model.Id == "Eq_Apc_11" then
				t.expect(row.Uses).toEqual({ "LAV-25", "Stryker" })
			end
		end
		t.expect(ids).toEqual({ "Eq_Apc_11", "Eq_Tank_11" })

		local saved = rows[1].Model.Id
		local reopened = equipment.turretCalibrationQueue(roster, appearances, eligible, function(id)
			return if id == saved then calibrated else definition(id)
		end)
		t.expect(#reopened).toBe(#rows - 1)
		t.expect(reopened[1].Model.Id).toBe(rows[2].Model.Id)
	end)
end
