--!nonstrict
return function(t)
	local World = require("../../support/ServiceWorld")
	local Store = require("../../support/FakeDataStore")
	t.test("실제 DataService 저장·퇴장·다른 서버 입장으로 군 소총 선택이 이어진다", function()
		local clock = World.newClock({ epoch = 1700000000 })
		local backend = Store.newBackend({ now = clock.now, sleep = clock.wait })
		local function server(name)
			local w = World.new({
				services = { "DataService", "FactionService", "RelationService", "WeaponService" },
				combat = { fakes = { "SpawnService", "ShopService" } },
				scheduler = true,
				sharedClock = clock,
				dataBackend = backend,
				serverName = name,
			})
			t.expect(w.init()).toBeNil()
			t.expect(w.start()).toBeNil()
			return w
		end
		local function join(w)
			local p = w.addPlayer("Owner", 4242)
			for _ = 1, 80 do
				if w.Services.DataService.isLoaded(p) then
					break
				end
				World.stepAll({ w }, 0.25, 0.25)
			end
			t.expect(w.Services.DataService.isLoaded(p)).toBe(true)
			w.fakes.ShopService.setUnlocked(p, "Eq_Rifle_09", true)
			w.spawnCharacter(p, "Military")
			return p
		end
		local a = server("RifleA")
		local p = join(a)
		t.expect(a.invoke(p, "Equipment.SelectRifle", "Eq_Rifle_09")).toBe(true)
		a.removePlayer(p)
		World.stepAll({ a }, 30, 0.25)
		local b = server("RifleB")
		local q = join(b)
		t.expect(b.Services.DataService.getProfileCopy(q).SelectedMilitaryRifle).toBe("Eq_Rifle_09")
		t.expect(b.Services.WeaponService.getEquippedWeaponId(q)).toBe("Eq_Rifle_09")
		t.expect(a.taskErrors).toEqual({})
		t.expect(b.taskErrors).toEqual({})
	end)
end
