--!nonstrict
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local expect = t.expect
	local names = t.load("shared/Names")

	t.test(
		"망원경 좌표는 해금한 군인만 보내고 같은 무전 채널에서 수신이 허용된 사람만 받는다",
		function()
			local world = ServiceWorld.new({
				services = { "FactionService", "RelationService", "RadioService" },
				vehicle = true,
				radio = true,
			})
			local blocked
			world.TextChatService.CanUserChatAsync = function()
				return true
			end
			world.TextChatService.CanUsersChatAsync = function(_, _sender, recipient)
				return recipient ~= blocked.UserId
			end
			expect(world.init()).toBeNil()
			world.start()
			local function join(name, faction)
				local player = world.addPlayer(name)
				world.addHuman(player, { faction = faction })
				return player
			end
			local sender = join("A", "Military")
			local teammate = join("B", "Military")
			blocked = join("C", "Military")
			local civilian = join("D", "Civilian")
			local event, send = names.Remote.RadioGrid, names.Remote.RadioSendGrid
			world.advance(1)
			expect(world.invoke(sender, send, 500, 500)).toBe(false)
			world.unlock(sender, names.Item.Mil_Binoculars_T1)
			world.advance(3)
			expect(world.invoke(sender, send, 500, 1000)).toBe(false)
			world.advance(3)
			expect(world.invoke(sender, send, 500, 500)).toBe(true)
			world.advance(1)
			expect(#world.firedTo(sender, event)).toBe(1)
			local messages = world.firedTo(teammate, event)
			expect(#messages).toBe(1)
			expect(messages[1].args[1]).toBe(world.Services.RadioService.getSnapshot(teammate).TargetChannelName)
			expect(messages[1].args[2]).toBe(500)
			expect(messages[1].args[3]).toBe(500)
			expect(#world.firedTo(blocked, event)).toBe(0)
			expect(#world.firedTo(civilian, event)).toBe(0)
		end
	)
end
