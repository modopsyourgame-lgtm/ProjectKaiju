--!nonstrict
-- SpawnChoiceService 시뮬레이션 스펙(실제 SpawnChoiceService·VehicleService·FactionService 소스를 ServiceWorld 의 가짜 세계에서 실행). 계약: docs/stages/stage-7b.md §3.5·§6·§9.2, D-192~D-195.
-- 사양 문장: "모든 군인이 항모 갑판을 스폰 지점으로 골라 …" / "군대는 기지에서 스폰한다." / "서버 권한".
-- 순수 규칙(validate 순서·listChoices·resolve·갑판 지점 계산)은 spawnchoice.spec·carrierdeck*.spec. 여기서는 연결부가 서버 사실(진영·항모 목록·캐릭터 위치)로 규칙을 부르고
-- 결과(상태·응답·알림·부활 CFrame)를 적용하는지 본다. 스폰 흐름 종단은 carrier_flow_sim.spec(진짜 SpawnService).
return function(t)
	local ServiceWorld = require("../../support/ServiceWorld")
	local MapWorld = require("../../support/MapWorld")
	local Vector3 = MapWorld.Vector3
	local expect = t.expect

	local SERVICES = { "FactionService", "RelationService", "CombatService", "VehicleService", "SpawnChoiceService" }
	local MILITARY, CIVILIAN = "Military", "Civilian"
	local GET, SET, CHANGED = "Spawn.GetChoices", "Spawn.SetChoice", "Spawn.ChoiceChanged"
	local CARRIER = "Mil_Carrier_T1"

	-- configMutate = { [섹션] = function(section) }, services 를 바꿀 수 있다
	local function newWorld(configMutate, services)
		local opts = { services = services or SERVICES, carrier = true, config = configMutate }
		local world = ServiceWorld.new(opts)
		expect(world.init()).toBeNil()
		world.start()
		world.Choice = world.Services.SpawnChoiceService
		world.Vehicle = world.Services.VehicleService
		return world
	end

	-- 호출 제한(조회 1/3·선택 2/4)이 시험을 방해하지 않게 호출 사이에 시계를 흘린다
	local function getChoices(world, player)
		world.advance(1.1)
		return world.invoke(player, GET)
	end

	local function setChoice(world, player, choice)
		world.advance(0.6)
		return world.invoke(player, SET, choice)
	end

	local function soldier(world, name)
		return (world.addAirPilot(name))
	end

	local function notices(world, player)
		local out = {}
		for _, record in world.firedTo(player, CHANGED) do
			table.insert(out, record.args[1])
		end
		return out
	end

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	t.describe("리모트 사전 생성", function()
		t.test(
			"Init 직후 알림 리모트가 이미 있다(클라이언트 WaitForChild 가 첫 알림까지 멈추지 않는다)",
			function()
				local world = newWorld()
				expect(world.remote(CHANGED) ~= nil).toBe(true)
				expect(world.remote(GET) ~= nil).toBe(true)
				expect(world.remote(SET) ~= nil).toBe(true)
				expect(#world.fired).toBe(0) -- 만들기만 하고 방송하지는 않는다
			end
		)
	end)

	t.describe("군대만 고를 수 있다", function()
		t.test("민간인·진영 없음: SetChoice 는 WrongFaction, GetChoices 는 nil", function()
			local world = newWorld()
			world.addCarrier()
			local civilian = world.addAirPilot("Civ", { faction = CIVILIAN })
			local unselected = world.addPlayer("None")
			expect({ setChoice(world, civilian, nil) }).toEqual({ false, "WrongFaction", nil })
			expect({ setChoice(world, civilian, "C1") }).toEqual({ false, "WrongFaction", nil })
			expect({ setChoice(world, unselected, nil) }).toEqual({ false, "WrongFaction", nil })
			expect(getChoices(world, civilian)).toBeNil()
			expect(getChoices(world, unselected)).toBeNil()
			expect(world.Choice.getChoice(civilian)).toBeNil()
		end)

		t.test(
			"접속이 끊긴 플레이어는 GetChoices 가 nil, setChoice 는 WrongFaction 이고 저장하지 않는다",
			function()
				local world = newWorld()
				world.addCarrier()
				local player = soldier(world, "Gone")
				world.removePlayer(player)
				expect(getChoices(world, player)).toBeNil()
				expect({ world.Choice.setChoice(player, nil) }).toEqual({ false, "WrongFaction" })
				expect(world.Choice.getChoice(player)).toBeNil()
			end
		)
	end)

	t.describe("SetChoice: 코드 4종(WrongFaction → Invalid → NotFound → Ok)", function()
		t.test(
			"nil = 기지(Ok), 살아 있는 아군 항모 식별자 = Ok, 응답의 세 번째 값은 현재 선택",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local id = carrier.CarrierId
				local player = soldier(world, "S")
				expect({ setChoice(world, player, id) }).toEqual({ true, "Ok", id })
				expect(world.Choice.getChoice(player)).toBe(id)
				expect({ setChoice(world, player, nil) }).toEqual({ true, "Ok", nil })
				expect(world.Choice.getChoice(player)).toBeNil()
			end
		)

		t.test(
			"Invalid: 문자열이 아니거나 빈 문자열이거나 MaxIdLength 를 넘는다(타입·길이)",
			function()
				local world = newWorld()
				world.addCarrier()
				local player = soldier(world, "S")
				local tooLong = string.rep("C", world.Config.Carrier.SpawnChoice.MaxIdLength + 1)
				for _, bad in { 42, true, {}, "", tooLong } do
					expect({ setChoice(world, player, bad) }).toEqual({ false, "Invalid", nil })
				end
				expect(world.Choice.getCounters().SetRejected).toBe(5)
			end
		)

		t.test("NotFound: 없는 식별자·파괴된 항모·항모가 아닌 차량·다른 진영 항모", function()
			local world = newWorld()
			local destroyer = world.addShip({ Driver = false })
			local alive = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
			local doomed = world.addCarrier({ Position = Vector3.new(900, 20, 800) })
			local doomedId = doomed.CarrierId
			world.Vehicle.damage(doomed.Vehicle, 1e9, { Kind = "Heavy" })
			local player = soldier(world, "S")
			for _, wrong in { "C999", doomedId, "Mil_Destroyer_T1", "C1" } do
				-- "C1" 은 구축함의 일련번호지만 항모 식별자가 아니다
				if wrong ~= alive.CarrierId then
					expect({ setChoice(world, player, wrong) }).toEqual({ false, "NotFound", nil })
				end
			end
			expect(destroyer.CarrierId).toBeNil()
			local info = world.load("Shared/Data/Vehicles").Info[CARRIER]
			info.Faction = CIVILIAN -- 군 항모가 아니면 군인이 고를 수 없다
			expect({ setChoice(world, player, alive.CarrierId) }).toEqual({ false, "NotFound", nil })
			info.Faction = MILITARY
			expect({ setChoice(world, player, alive.CarrierId) }).toEqual({ true, "Ok", alive.CarrierId })
		end)

		t.test(
			"실패한 요청은 이전 선택을 지우지 않는다(응답이 현재 선택을 알려 준다)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				expect({ setChoice(world, player, "C999") }).toEqual({ false, "NotFound", carrier.CarrierId })
				expect({ setChoice(world, player, 7) }).toEqual({ false, "Invalid", carrier.CarrierId })
				expect(world.Choice.getChoice(player)).toBe(carrier.CarrierId)
			end
		)

		t.test("사망·부활 대기 중에도 다음 부활 위치를 고를 수 있다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			player.Character:FindFirstChildOfClass("Humanoid").Health = 0
			expect({ setChoice(world, player, carrier.CarrierId) }).toEqual({ true, "Ok", carrier.CarrierId })
		end)

		t.test("카운터: 성공 횟수(기지 선택 포함)와 거절 횟수", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			setChoice(world, player, carrier.CarrierId)
			setChoice(world, player, nil)
			setChoice(world, player, "C999")
			local counters = world.Choice.getCounters()
			expect(counters.Sets).toBe(2)
			expect(counters.SetRejected).toBe(1)
		end)
	end)

	t.describe("GetChoices: 서버가 아는 항모 목록", function()
		t.test(
			"항모가 없으면 Carriers 가 비고 Current = nil, 응답마다 Seq 가 늘고 선택을 바꿔도 늘어난다",
			function()
				local world = newWorld()
				local player = soldier(world, "S")
				local first = getChoices(world, player)
				expect(first.Carriers).toEqual({})
				expect(first.Current).toBeNil()
				local second = getChoices(world, player)
				expect(second.Seq).toBeGreaterThan(first.Seq)
				local carrier = world.addCarrier()
				setChoice(world, player, carrier.CarrierId)
				local third = getChoices(world, player)
				expect(third.Seq).toBeGreaterThan(second.Seq)
				expect(third.Current).toBe(carrier.CarrierId)
			end
		)

		t.test(
			"항목 = 식별자·소유자 이름(접속 중 소유자의 DisplayName, 없으면 nil)·내 것 여부·갑판 사용 가능",
			function()
				local world = newWorld()
				local owner = soldier(world, "Owner")
				owner.DisplayName = "Kim"
				local viewer = soldier(world, "Viewer")
				local owned = world.addCarrier({ Owner = owner })
				local ownerless = world.addCarrier({ Position = Vector3.new(900, 20, -300), Speed = 12 })
				local list = getChoices(world, viewer).Carriers
				expect(#list).toBe(2)
				expect(list[1]).toEqual({ Id = owned.CarrierId, OwnerName = "Kim", IsMine = false, DeckUsable = true })
				expect(list[2]).toEqual({
					Id = ownerless.CarrierId,
					OwnerName = nil,
					IsMine = false,
					DeckUsable = false,
				})
				local mine = getChoices(world, owner).Carriers
				expect(mine[1].IsMine).toBe(true)
				expect(mine[2].IsMine).toBe(false)
			end
		)

		t.test("DeckUsable 경계: 속력이 MaxSummonSpeed 이하면 true(경계 포함), 넘으면 false", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			local limit = world.Config.Carrier.Deck.MaxSummonSpeed
			world.setCarrierSpeed(carrier, limit)
			expect(getChoices(world, player).Carriers[1].DeckUsable).toBe(true)
			world.setCarrierSpeed(carrier, limit + 0.01)
			expect(getChoices(world, player).Carriers[1].DeckUsable).toBe(false)
		end)

		t.test("내 항모가 먼저 나오고(소유자 기준), 개수는 MaxListed 까지만 담는다", function()
			local world = newWorld({
				Carrier = function(section)
					section.SpawnChoice.MaxListed = 2
				end,
			})
			local other = soldier(world, "Other")
			local me = soldier(world, "Me")
			local first = world.addCarrier({ Owner = other, Position = Vector3.new(900, 20, 300) })
			local second = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
			local third = world.addCarrier({ Owner = me, Position = Vector3.new(900, 20, 900) })
			local list = getChoices(world, me).Carriers
			expect(#list).toBe(2)
			expect(list[1].Id).toBe(third.CarrierId)
			expect(list[2].Id).toBe(first.CarrierId)
			expect(second.CarrierId).never.toBeNil()
		end)

		t.test("파괴된 항모·다른 진영 항모는 목록에 없고 Current 도 nil 이 된다", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			setChoice(world, player, carrier.CarrierId)
			local info = world.load("Shared/Data/Vehicles").Info[CARRIER]
			info.Faction = CIVILIAN
			local snapshot = getChoices(world, player)
			expect(snapshot.Carriers).toEqual({})
			expect(snapshot.Current).toBeNil() -- 저장된 선택은 있어도 쓸 수 없다
			info.Faction = MILITARY
			expect(getChoices(world, player).Current).toBe(carrier.CarrierId)
		end)
	end)

	t.describe(
		"폴백: 선택한 항모가 사라지면 오류 없이 기지로 돌아가고 본인에게만 한 번 알린다",
		function()
			local function chosen(world)
				local carrier = world.addCarrier()
				local player = soldier(world, "Chooser")
				setChoice(world, player, carrier.CarrierId)
				return carrier, player
			end

			t.test(
				"항모 디스폰: 그 항모를 고른 사람만 선택이 지워지고 CarrierGone 알림 1회",
				function()
					local world = newWorld()
					local carrier, player = chosen(world)
					local bystander = soldier(world, "Base")
					local other = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
					local otherChooser = soldier(world, "Other")
					setChoice(world, otherChooser, other.CarrierId)
					world.Vehicle.despawn(carrier.Vehicle, "Server")
					expect(world.Choice.getChoice(player)).toBeNil()
					local sent = notices(world, player)
					expect(#sent).toBe(1)
					expect(sent[1].Current).toBeNil()
					expect(sent[1].Reason).toBe("CarrierGone")
					expect(sent[1].Seq).toBeGreaterThan(0)
					expect(#notices(world, bystander)).toBe(0)
					expect(world.Choice.getChoice(otherChooser)).toBe(other.CarrierId) -- 다른 항모를 고른 사람은 그대로
					expect(#notices(world, otherChooser)).toBe(0)
					expect(world.Choice.getCounters().Fallbacks).toBe(1)
				end
			)

			t.test(
				"항모 파괴도 같다. 그 뒤 부활 위치는 기지(nil)이고 알림은 다시 가지 않는다",
				function()
					local world = newWorld()
					local carrier, player = chosen(world)
					world.Vehicle.damage(carrier.Vehicle, 1e9, { Kind = "Heavy" })
					expect(world.Choice.getChoice(player)).toBeNil()
					expect(#notices(world, player)).toBe(1)
					expect(world.spawnOverride(player)).toBeNil() -- 기존 기지 스폰 흐름으로
					expect(#notices(world, player)).toBe(1)
					expect(world.Choice.getCounters().Fallbacks).toBe(1)
				end
			)

			t.test("소유자가 나가서 항모가 사라져도 같다", function()
				local world = newWorld()
				local owner = soldier(world, "Owner")
				local carrier = world.addCarrier({ Owner = owner })
				local player = soldier(world, "Chooser")
				setChoice(world, player, carrier.CarrierId)
				world.removePlayer(owner)
				expect(world.Vehicle.getCarrier(carrier.CarrierId)).toBeNil()
				expect(world.Choice.getChoice(player)).toBeNil()
				expect(#notices(world, player)).toBe(1)
			end)

			t.test(
				"알림 사유가 꺼져 있으면(NoticeReasons.CarrierGone = false) 조용히 지운다",
				function()
					local world = newWorld({
						Carrier = function(section)
							section.SpawnChoice.NoticeReasons.CarrierGone = false
						end,
					})
					local carrier, player = chosen(world)
					world.Vehicle.despawn(carrier.Vehicle, "Server")
					expect(world.Choice.getChoice(player)).toBeNil()
					expect(#notices(world, player)).toBe(0)
				end
			)

			t.test(
				"이벤트를 놓쳐도(항모가 군 항모가 아니게 됨) 부활 시점에 폴백한다: 선택을 지우고 알리고 기지(nil)",
				function()
					local world = newWorld()
					local _, player = chosen(world)
					local info = world.load("Shared/Data/Vehicles").Info[CARRIER]
					info.Faction = CIVILIAN
					expect(world.spawnOverride(player)).toBeNil()
					expect(world.Choice.getChoice(player)).toBeNil()
					expect(#notices(world, player)).toBe(1)
					expect(world.Choice.getCounters().Fallbacks).toBe(1)
					expect(world.Choice.getCounters().DeckSpawns).toBe(0)
				end
			)

			t.test(
				"항모 소멸 뒤 다시 고를 수 있다(남은 선택이 새 선택을 막지 않는다)",
				function()
					local world = newWorld()
					local carrier, player = chosen(world)
					world.Vehicle.despawn(carrier.Vehicle, "Server")
					local next = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
					expect({ setChoice(world, player, next.CarrierId) }).toEqual({ true, "Ok", next.CarrierId })
				end
			)
		end
	)

	t.describe("진영 전환·이탈이면 선택이 지워진다", function()
		t.test(
			"진영 전환: 선택을 지운다. Faction 알림 사유는 기본 꺼짐(조용히), 켜면 한 번 알린다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				expect(select(1, world.select(player, CIVILIAN))).toBe(true)
				expect(world.Choice.getChoice(player)).toBeNil()
				expect(#notices(world, player)).toBe(0)
				expect(select(1, world.select(player, MILITARY))).toBe(true)
				expect(world.Choice.getChoice(player)).toBeNil() -- 군대로 돌아와도 이전 선택은 없다

				local loud = newWorld({
					Carrier = function(section)
						section.SpawnChoice.NoticeReasons.Faction = true
					end,
				})
				local c2 = loud.addCarrier()
				local p2 = soldier(loud, "S2")
				setChoice(loud, p2, c2.CarrierId)
				loud.select(p2, CIVILIAN)
				local sent = notices(loud, p2)
				expect(#sent).toBe(1)
				expect(sent[1].Reason).toBe("Faction")
				loud.select(p2, MILITARY) -- 선택이 없으니 또 알리지 않는다
				expect(#notices(loud, p2)).toBe(1)
			end
		)

		t.test(
			"진영이 군대가 아니게 된 플레이어의 남은 선택은 부활 위치 계산에서도 지워진다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				local override = world.fakes.SpawnService.spawnOverrides[MILITARY][1].Fn -- 스폰이 시작된 뒤(진영은 군대) 호출만 늦게 오는 경우
				world.Services.FactionService.getFaction = function()
					return CIVILIAN -- 전환 이벤트 없이 진영 조회만 바뀐 경우(방어)
				end
				expect(override(player)).toBeNil()
				expect(world.Choice.getChoice(player)).toBeNil()
			end
		)

		t.test("이탈(PlayerRemoving): 상태가 삭제된다(접속 동안만 유지)", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			setChoice(world, player, carrier.CarrierId)
			world.removePlayer(player)
			expect(world.Choice.getChoice(player)).toBeNil()
			expect(#notices(world, player)).toBe(0)
		end)
	end)

	t.describe("갑판 부활 위치(SpawnService 오버라이드)", function()
		t.test(
			"선택이 없으면 nil(기지 흐름), 서비스가 오버라이드를 군대에 한 번 등록한다",
			function()
				local world = newWorld()
				local player = soldier(world, "S")
				expect(world.spawnOverride(player)).toBeNil()
				expect(#world.spawnChoiceCalls).toBe(1)
				expect(world.spawnChoiceCalls[1].Faction).toBe(MILITARY)
				expect(world.Choice.getCounters().DeckSpawns).toBe(0)
			end
		)

		t.test(
			"선택한 항모의 갑판 부활 지점 월드 좌표(루트 높이)·방향으로 CFrame 을 돌려준다",
			function()
				local world = newWorld()
				local carrier = world.addCarrier({ Yaw = 90, Position = Vector3.new(500, 25, -200) })
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				local cframe = world.spawnOverride(player)
				expect(MapWorld.typeof(cframe)).toBe("CFrame")
				local expected = world.deckSpawnWorld(carrier, 1)
				near(cframe.Position, expected.Position.X, expected.Position.Y, expected.Position.Z)
				expect(cframe.Position.Y).toBeNear(25 + 7 + world.Config.Carrier.Spawn.HeightOffset, 1e-6)
				expect(cframe.LookVector.X).toBeNear(-math.sin(expected.Yaw), 1e-6)
				expect(cframe.LookVector.Z).toBeNear(-math.cos(expected.Yaw), 1e-6)
				expect(world.Choice.getCounters().DeckSpawns).toBe(1)
			end
		)

		t.test("항모가 움직인 뒤에는 그때의 위치·방향에서 계산한다", function()
			local world = newWorld()
			local carrier = world.addCarrier({ Yaw = 0, Position = Vector3.new(100, 20, 200) })
			local player = soldier(world, "S")
			setChoice(world, player, carrier.CarrierId)
			local before = world.spawnOverride(player).Position
			world.moveVehicle(carrier.Vehicle, Vector3.new(700, 30, -400))
			local after = world.spawnOverride(player).Position
			-- 두 번째 지점(순환)이라 첫 지점과 같지는 않지만 항모 이동량만큼 간 곳에 있다
			local second = world.deckSpawnWorld(carrier, 2).Position
			near(after, second.X, second.Y, second.Z)
			expect(after.X - before.X).toBeGreaterThan(500)
		end)

		t.test("지점은 순환한다(6곳 뒤 처음으로 돌아온다)", function()
			local world = newWorld()
			local carrier = world.addCarrier()
			local player = soldier(world, "S")
			setChoice(world, player, carrier.CarrierId)
			local count = #world.load("Shared/Data/Vehicles").Info[CARRIER].Deck.Spawns
			for index = 1, count + 2 do
				local expected = world.deckSpawnWorld(carrier, (index - 1) % count + 1).Position
				local position = world.spawnOverride(player).Position
				near(position, expected.X, expected.Y, expected.Z)
			end
		end)

		t.test(
			"다른 접속자가 서 있는 지점은 피한다(내 캐릭터·죽은 캐릭터는 세지 않는다)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				local blocker = soldier(world, "Blocker")
				local first = world.deckSpawnWorld(carrier, 1).Position
				world.moveVehicle(blocker.Character, first)
				local second = world.deckSpawnWorld(carrier, 2).Position
				near(world.spawnOverride(player).Position, second.X, second.Y, second.Z) -- 1 번 사용 중 → 2 번
				-- 내 캐릭터는 세지 않는다: 3 번 지점에 내가 서 있어도 차례(3 번)에 쓸 수 있다
				local third = world.deckSpawnWorld(carrier, 3).Position
				world.moveVehicle(player.Character, third)
				near(world.spawnOverride(player).Position, third.X, third.Y, third.Z)
				-- 죽은 캐릭터는 사용 중이 아니다: 4 번 지점의 사람이 죽었으면 4 번을 쓴다
				local fourth = world.deckSpawnWorld(carrier, 4).Position
				world.moveVehicle(blocker.Character, fourth)
				blocker.Character:FindFirstChildOfClass("Humanoid").Health = 0
				near(world.spawnOverride(player).Position, fourth.X, fourth.Y, fourth.Z)
			end
		)

		t.test(
			"모든 지점이 사용 중이면 순환 차례의 지점을 그대로 쓴다(스폰이 막히지 않는다)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				local count = #world.load("Shared/Data/Vehicles").Info[CARRIER].Deck.Spawns
				for index = 1, count do
					local stander = soldier(world, "Stander" .. index)
					local position = world.deckSpawnWorld(carrier, index).Position
					world.moveVehicle(stander.Character, position)
				end
				local first = world.deckSpawnWorld(carrier, 1).Position
				near(world.spawnOverride(player).Position, first.X, first.Y, first.Z)
				local second = world.deckSpawnWorld(carrier, 2).Position
				near(world.spawnOverride(player).Position, second.X, second.Y, second.Z)
			end
		)

		t.test("항모마다 순환 커서가 따로다", function()
			local world = newWorld()
			local a = world.addCarrier({ Position = Vector3.new(900, 20, 300) })
			local b = world.addCarrier({ Position = Vector3.new(900, 20, -600) })
			local one, two = soldier(world, "One"), soldier(world, "Two")
			setChoice(world, one, a.CarrierId)
			setChoice(world, two, b.CarrierId)
			world.spawnOverride(one)
			world.spawnOverride(one)
			local firstOfB = world.deckSpawnWorld(b, 1).Position
			near(world.spawnOverride(two).Position, firstOfB.X, firstOfB.Y, firstOfB.Z) -- b 의 커서는 아직 처음
		end)
	end)

	t.describe("서비스 수명·연결", function()
		t.test(
			"호출 제한이 설정대로 걸린다(조회 1/3: 네 번째 즉시 호출은 nil, 선택 2/4: 다섯 번째)",
			function()
				local world = newWorld()
				local carrier = world.addCarrier()
				local overrides = world.Config.Net.RateLimitOverrides
				expect(overrides[GET]).toEqual({ PerSecond = 1, Burst = 3 })
				expect(overrides[SET]).toEqual({ PerSecond = 2, Burst = 4 })
				local player = soldier(world, "S")
				for _ = 1, 3 do
					expect(world.invoke(player, GET)).never.toBeNil()
				end
				expect(world.invoke(player, GET)).toBeNil()
				for _ = 1, 4 do
					expect(select(1, world.invoke(player, SET, carrier.CarrierId))).toBe(true)
				end
				expect(world.invoke(player, SET, carrier.CarrierId)).toBeNil()
				world.advance(1.5) -- 시간이 지나면 다시 받는다
				expect(world.invoke(player, GET)).never.toBeNil()
			end
		)

		t.test(
			"Init 을 다시 불러도 오버라이드·알림 연결이 겹치지 않는다(한 번만 불리고 알림도 한 번)",
			function()
				local world = newWorld({
					Carrier = function(section)
						section.SpawnChoice.NoticeReasons.Faction = true
					end,
				})
				expect(world.init()).toBeNil()
				expect(world.init()).toBeNil()
				local carrier = world.addCarrier()
				local player = soldier(world, "S")
				setChoice(world, player, carrier.CarrierId)
				expect(world.spawnOverride(player)).never.toBeNil()
				expect(#world.spawnChoiceCalls).toBe(1) -- 오버라이드 하나
				world.Vehicle.despawn(carrier.Vehicle, "Server")
				expect(#notices(world, player)).toBe(1) -- 시그널 연결 하나
				local other = world.addCarrier({ Position = Vector3.new(900, 20, -300) })
				setChoice(world, player, other.CarrierId)
				world.select(player, CIVILIAN)
				expect(#notices(world, player)).toBe(2) -- 진영 전환 알림도 한 번
				expect({ setChoice(world, soldier(world, "S2"), nil) }).toEqual({ true, "Ok", nil }) -- 핸들러가 살아 있다
			end
		)

		t.test(
			"SpawnService·VehicleService 가 없어도 Init 이 되고 항모 목록은 비어 있다(없는 서비스는 nil 검사)",
			function()
				local world = newWorld(nil, { "FactionService", "SpawnChoiceService" })
				local player = world.addPlayer("S")
				world.select(player, MILITARY)
				expect(getChoices(world, player).Carriers).toEqual({})
				expect({ setChoice(world, player, "C1") }).toEqual({ false, "NotFound", nil })
				expect({ setChoice(world, player, nil) }).toEqual({ true, "Ok", nil })
			end
		)

		t.test("Priority 는 79(VehicleService 76·VehicleWeaponService 78 뒤)", function()
			local world = newWorld()
			expect(world.Choice.Priority).toBe(79)
			expect(world.Choice.Priority).toBeGreaterThan(world.Vehicle.Priority)
		end)
	end)
end
