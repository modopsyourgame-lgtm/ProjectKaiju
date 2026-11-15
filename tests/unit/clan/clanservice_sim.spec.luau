--!nonstrict
-- 실제 ClanService와 Net을 같은 서버의 플레이어 및 독립 서버로 검증한다.
local ServiceWorld = require("../../support/ServiceWorld")

return function(t)
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Civilian, Military, Monster = Names.Faction.Civilian, Names.Faction.Military, Names.Faction.Monster

	local function newWorld()
		local world = ServiceWorld.new({
			scheduler = true,
			services = { "FactionService", "RelationService", "ClanService" },
			config = {
				Clan = function(c)
					c.SubchannelsEnabled = true
				end,
			}, -- 폐기된 하위 채널 정리의 호환 회귀 검사
		})
		world.init()
		world.start()
		return world, world.Services.ClanService
	end

	local function request(world, player, remote, ...)
		local ok, code = world.clanCall(player, remote, ...)
		expect(code).toBe("Ok")
		expect(ok).toBe(true)
	end

	t.test(
		"퇴장하면 현재 진영을 포함한 세 클랜에서 빠지고 접속을 다시 해도 복원되지 않는다",
		function()
			local world, clans = newWorld()
			local owner = world.addPlayer("Owner", 100)
			local ids = {}
			for _, faction in { Civilian, Military, Monster } do
				request(world, owner, "Create", faction, "Alpha")
				ids[faction] = clans.getClanId(owner, faction)
				world.advance(world.Config.Clan.CreateCooldown + 1)
			end
			expect((world.select(owner, Military))).toBe(true)
			expect(clans.getActiveClanId(owner)).toBe(ids[Military])
			world.removePlayer(owner)
			world.advance(1)
			for _, id in ids do
				expect(clans.getClanInfo(id)).toBeNil()
				expect(clans.getChannels(id)).toEqual({})
			end
			local rejoined = world.addPlayer("Owner", 100)
			expect(world.clanCall(rejoined, "GetState").Slots).toEqual({})
			expect(world.taskErrors).toEqual({})
		end
	)

	t.test(
		"같은 시각에 가입해도 실제 가입 순서로 승계하고 마지막 퇴장 때 채널을 삭제한다",
		function()
			local world, clans = newWorld()
			local owner = world.addPlayer("Owner", 100)
			local first = world.addPlayer("First", 300)
			local second = world.addPlayer("Second", 200)
			for _, player in { owner, first, second } do
				expect((world.select(player, Military))).toBe(true)
			end
			request(world, owner, "Create", Military, "Alpha")
			local id = clans.getClanId(owner, Military)
			local listed = world.clanCall(first, "GetState").Lists[Military][1]
			expect(listed.ClanId).toBe(id)
			request(world, first, "JoinByName", Military, "a-lpha")
			request(world, second, "Join", Military, id)
			expect(clans.areSameClan(owner, first)).toBe(true)
			request(world, owner, "AddChannel", Military, "Squad")
			local changed = {}
			clans.ClanChannelsChanged:Connect(function(clanId)
				table.insert(changed, clanId)
			end)

			world.removePlayer(owner)
			world.advance(1)
			expect(clans.getClanInfo(id).OwnerUserId).toBe(first.UserId)
			expect(world.clanCall(first, "GetState").Slots[Military].CanManageChannels).toBe(true)
			expect(#clans.getChannels(id)).toBe(1)
			expect(clans.areSameClan(first, second)).toBe(true)

			request(world, first, "Leave", Military)
			expect(clans.getClanInfo(id).OwnerUserId).toBe(second.UserId)
			expect(clans.areSameClan(first, second)).toBe(false)
			world.removePlayer(second)
			world.advance(1)
			expect(clans.getClanInfo(id)).toBeNil()
			expect(clans.getChannels(id)).toEqual({})
			expect(changed).toEqual({ id })
			expect(world.clanCall(first, "GetState").Lists[Military]).toEqual({})
			request(world, first, "Create", Military, "Alpha")
			expect(clans.getClanId(first, Military)).never.toBe(id)
			expect(world.taskErrors).toEqual({})
		end
	)

	t.test("각 서버는 같은 이름을 독립적으로 사용할 수 있다", function()
		local a = newWorld()
		local b = newWorld()
		local first = a.addPlayer("First", 100)
		local second = b.addPlayer("Second", 100)
		request(a, first, "Create", Civilian, "Alpha")
		expect(b.clanCall(second, "GetState").Lists[Civilian]).toEqual({})
		request(b, second, "Create", Civilian, "Alpha")
		a.removePlayer(first)
		expect(b.clanCall(second, "GetState").Slots[Civilian].IsOwner).toBe(true)
	end)

	t.test("클랜장만 삭제할 수 있고 삭제 즉시 멤버 슬롯과 채널을 비운다", function()
		local world, clans = newWorld()
		local owner = world.addPlayer("Owner", 100)
		local member = world.addPlayer("Member", 200)
		request(world, owner, "Create", Civilian, "Alpha")
		local id = clans.getClanId(owner, Civilian)
		request(world, member, "Join", Civilian, id)
		request(world, owner, "AddChannel", Civilian, "Squad")
		local ok, code = world.clanCall(member, "Delete", Civilian)
		expect(ok).toBe(false)
		expect(code).toBe("NotOwner")
		request(world, owner, "Delete", Civilian)
		expect(clans.getClanId(member, Civilian)).toBeNil()
		expect(clans.getClanId(owner, Civilian)).toBeNil()
		expect(clans.getChannels(id)).toEqual({})
	end)

	t.test("이름 필터 중에 퇴장하면 늦게 완료된 요청이 새 클랜을 만들지 못한다", function()
		local world = newWorld()
		local player = world.addPlayer("Owner", 100)
		world.text:setLatency(1)
		local call = world.clanCallAsync(player, "Create", Civilian, "Alpha")
		expect(call.done).toBe(false)
		world.removePlayer(player)
		world.advance(2)
		local rejoined = world.addPlayer("Owner", 100)
		expect(call.results[1]).toBe(false)
		expect(call.results[2]).toBe("NotLoaded")
		expect(world.clanCall(rejoined, "GetState").Lists[Civilian]).toEqual({})
	end)
end
