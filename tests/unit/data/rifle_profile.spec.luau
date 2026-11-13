--!nonstrict
return function(t)
	local schema = t.load("shared/Logic/ProfileSchema")
	local opts = { Now = 1, MaxBalance = 10000, MaxRecoveredBytes = 1000, MaxRecoveredEntries = 10 }
	t.test("버전 1 프로필은 기존 자산을 보존하고 소총 선택 필드를 복원한다", function()
		local old = {
			Version = 1,
			Points = 300,
			Unlocked = { Eq_Rifle_02 = true },
			MonsterUpgrades = { Bio_Land_T1 = { MaxHealth = 2 } },
			SelectedMilitaryRifle = "Eq_Rifle_02",
		}
		local p, report = schema.sanitize(old, opts)
		t.expect(p.Version).toBe(2)
		t.expect(report.Migrated).toBe(true)
		t.expect(p.SelectedMilitaryRifle).toBe("Eq_Rifle_02")
		t.expect(p.Points).toBe(old.Points)
		t.expect(p.Unlocked).toEqual(old.Unlocked)
		t.expect(p.MonsterUpgrades).toEqual(old.MonsterUpgrades)
		t.expect(old.Version).toBe(1)
		old.SelectedMilitaryRifle = 123
		p = schema.sanitize(old, opts)
		t.expect(p.SelectedMilitaryRifle).toBeNil()
		t.expect(p.Recovered.SelectedMilitaryRifle).toBe(123)
	end)
end
