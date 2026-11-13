--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	local function setup(saved)
		local w = World.new({
			services = { "FactionService", "RelationService", "WeaponService" },
			combat = { fakes = { "SpawnService", "ShopService", "DataService" } },
		})
		t.expect(w.init()).toBeNil()
		local p = w.addPlayer("RifleOwner")
		local data = w.fakes.DataService
		data.profiles[p] = { SelectedMilitaryRifle = saved, Points = 1250, Unlocked = {}, MonsterUpgrades = {} }
		w.fakes.ShopService.setUnlocked(p, "Eq_Rifle_02", true)
		w.fakes.ShopService.setUnlocked(p, "Eq_Rifle_09", true)
		data.loadProfile(p)
		local character = w.spawnCharacter(p, "Military")
		return w, p, character, data
	end
	t.test("선택한 군 소총을 저장하고 새 서버 및 부활에서 복원한다", function()
		local w, p, character, data = setup()
		t.expect(w.invoke(p, "Equipment.SelectRifle", "Eq_Rifle_02")).toBe(true)
		t.expect(data.profiles[p].SelectedMilitaryRifle).toBe("Eq_Rifle_02")
		local old = character:FindFirstChild("HeldWeapon")
		t.expect(w.invoke(p, "Equipment.SelectRifle", "Eq_Rifle_09")).toBe(true)
		t.expect(old.Parent).toBeNil()
		t.expect(character:FindFirstChild("HeldWeapon"):GetAttribute("AssetId")).toBe("Eq_Rifle_09")
		local nextWorld, q, nextCharacter, nextData = setup(data.profiles[p].SelectedMilitaryRifle)
		t.expect(nextWorld.Services.WeaponService.getEquippedWeaponId(q)).toBe("Eq_Rifle_09")
		t.expect(nextCharacter:FindFirstChild("HeldWeapon"):GetAttribute("AssetId")).toBe("Eq_Rifle_09")
		t.expect(nextData.profiles[q].Points).toBe(1250)
		w.spawnCharacter(p, "Military")
		t.expect(w.Services.WeaponService.getEquippedWeaponId(p)).toBe("Eq_Rifle_09")
	end)
	t.test("저장 실패·미해금·민간 무기는 선택값과 현재 외형을 바꾸지 않는다", function()
		local w, p, c, data = setup("Eq_Rifle_02")
		local before = c:FindFirstChild("HeldWeapon")
		t.expect(w.invoke(p, "Equipment.SelectRifle", "Eq_Rifle_16")).toBe(false)
		t.expect(w.invoke(p, "Equipment.SelectRifle", "Wpn_Pistol_T1")).toBe(false)
		data.releaseProfile(p)
		t.expect(w.invoke(p, "Equipment.SelectRifle", "Eq_Rifle_09")).toBe(false)
		t.expect(c:FindFirstChild("HeldWeapon")).toBe(before)
		t.expect(data.profiles[p].SelectedMilitaryRifle).toBe("Eq_Rifle_02")
	end)
	t.test("늦게 로드된 프로필을 적용하고 잠긴 저장값은 기본 소총으로 돌아간다", function()
		local w, p, _, data = setup("Eq_Rifle_16")
		t.expect(w.Services.WeaponService.getEquippedWeaponId(p)).toBe("Wpn_Rifle_T1")
		data.profiles[p].SelectedMilitaryRifle = "Eq_Rifle_09"
		data.loadProfile(p)
		t.expect(w.Services.WeaponService.getEquippedWeaponId(p)).toBe("Eq_Rifle_09")
	end)
end
