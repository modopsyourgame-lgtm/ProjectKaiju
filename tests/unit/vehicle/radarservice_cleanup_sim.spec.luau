--!nonstrict
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3, CFrame = MapWorld.Vector3, MapWorld.CFrame
	local expect = t.expect

	t.describe("레이더 락온 수명", function()
		t.test("포착 대상 퇴장과 레이더 탑승 해제에 즉시 락온을 비운다", function()
			local world = ServiceWorld.new({
				services = { "FactionService", "VehicleService", "RadarService" },
				vehicle = true,
			})
			expect(world.init()).toBeNil()
			world.start()
			local vehicle, radar = world.Services.VehicleService, world.Services.RadarService
			local driver = world.addPlayer("Radar")
			local point = Vector3.new(50, 22, 0)
			world.addHuman(driver, { faction = "Military", position = point })
			local truck = vehicle.summonForTest("Mil_RadarTruck_T1", CFrame.new(point))
			world.triggerSeat(driver, truck:FindFirstChild("SeatDriver"))

			local function lockMonster(name)
				local player = world.addPlayer(name)
				world.spawnMonster(player, { monsterId = "Bio_Land_T1", position = point })
				world.fireEvent(driver, "Radar.Lock", player.UserId)
				expect(radar.getLockedTarget(player.UserId)).toBe(player.Character)
				expect(radar.getStateCounts()).toEqual({ Locks = 1, Recipients = 2 })
				return player
			end

			local first = lockMonster("First")
			world.removePlayer(first)
			expect(radar.getStateCounts()).toEqual({ Locks = 0, Recipients = 1 })
			world.advance(1)

			local second = lockMonster("Second")
			vehicle.eject(driver)
			expect(radar.getLockedTarget(second.UserId)).toBeNil()
			expect(radar.getStateCounts().Locks).toBe(0)
		end)

		t.test(
			"선택적 시험 표적을 포착·락온하고 제거 즉시 발사 대상으로 쓰지 않는다",
			function()
				local world = ServiceWorld.new({
					services = { "FactionService", "VehicleService", "RadarService" },
					vehicle = true,
				})
				local model = world.newInstance("Model", "시험 표적")
				local part = world.newInstance("Part", "HumanoidRootPart")
				local position = Vector3.new(50, 22, 0)
				part.Position = position
				part.Parent = model
				model.PrimaryPart = part
				model.Parent = world.workspace
				local id = -1000000
				local targets = { [id] = model }
				world.ctx.Services.DevTools = {
					getTarget = function(key)
						return targets[key]
					end,
					getTargets = function()
						return targets
					end,
				}
				expect(world.init()).toBeNil()
				world.start()
				local vehicle, radar = world.Services.VehicleService, world.Services.RadarService
				local driver = world.addPlayer("Radar")
				world.addHuman(driver, { faction = "Military", position = position })
				local truck = vehicle.summonForTest("Mil_RadarTruck_T1", CFrame.new(position))
				world.triggerSeat(driver, truck:FindFirstChild("SeatDriver"))
				world.fireEvent(driver, "Radar.Lock", id)
				expect(radar.getLockedTarget(id)).toBe(model)
				targets[id] = nil
				expect(radar.getLockedTarget(id)).toBeNil()
				world.advance(1)
				expect(radar.getStateCounts().Locks).toBe(0)
			end
		)
	end)
end
