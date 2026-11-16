--!nonstrict
-- 항공형 비행 클라이언트(Controllers/FlightController) 시뮬레이션 스펙. 계약: docs/stages/stage-5b.md §3.8·§6·§9.2.
-- 진짜 컨트롤러·View·순수 규칙(Flight·FlightHudState)을 ClientWorld(opts.detectflight)의 가짜 Roblox 세계에서 실행한다(시간은 world.step 의 가짜 시계).
-- 사양: "항공형: 속도 위주. 비행과 착륙(지상 이동)을 전환할 수 있다." "PC 와 모바일 모두 지원."
-- 확인하는 것: 키(F)·터치 버튼 → Monster.ToggleFlight(인자 없음·로컬 쿨다운·채팅 중/처리된 입력/괴수 아님/항공형 아님/죽음/Enabled 끔은 무시)·
--   MonsterFlying 에 반응해 제약 생성/파괴(속성값·PlatformStand/AutoRotate 저장과 복원·멱등)·매 프레임 VectorVelocity(대각선·상승/하강·고도 제한·속도 상한)·카메라 수평 방향 정렬·
--   사망/진영/스폰 단계/캐릭터 교체 시 정리·Heartbeat 연결 수·정리. HUD 는 client_flighthud_sim.spec.
-- 확인하지 못하는 것: 실제 물리(중력·충돌·PlatformStand 중 MoveDirection 갱신) → PROGRESS.md 의 "사용자 직접 확인 목록".
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local FlightConfig = t.load("shared/Config/Monster").Flight

	local TOGGLE = Names.Remote.MonsterToggleFlight
	local AIR, LAND = Names.Item.Bio_Air_T1, Names.Item.Bio_Land_T1
	local ATTR = Names.Attr
	local COOLDOWN = FlightConfig.ToggleCooldown + FlightConfig.Client.ToggleCooldownMargin -- 클라이언트 로컬 쿨다운(서버 쿨다운 + 여유)
	local VERTICAL = FlightConfig.VerticalSpeed
	local MAX_ALTITUDE = FlightConfig.MaxAltitude
	local MAX_SPEED = FlightConfig.MaxSpeed
	local SPEED = 100 -- 시험용 서버 비행 속도(Attr.MonsterFlightSpeed)
	local BASE_Y = 20 -- 시험용 고도 기준 높이(Attr.MonsterFlightBaseY)

	local function near(vector, x, y, z)
		expect(vector.X).toBeNear(x, 1e-6)
		expect(vector.Y).toBeNear(y, 1e-6)
		expect(vector.Z).toBeNear(z, 1e-6)
	end

	-- 비행 컨트롤러가 든 세계. 카메라는 (0,10,0)에서 -Z 를 본다.
	local function buildWorld(opts)
		opts = opts or {}
		local world = ClientWorld.new({
			controllers = { "FlightController" },
			detectflight = true,
			screen = opts.screen or { 1280, 720 },
			touchOnly = opts.touchOnly,
			config = function(config)
				config.DesktopControls.Enabled = false
				if opts.config then
					opts.config(config)
				end
			end,
		})
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50))
		world.boot()
		return world
	end

	-- 괴수 진영 + 내 괴수 몸(기본 항공형) + (기본) 살아 있음. 돌려주는 값: 모델
	local function spawnMonster(world, o)
		o = o or {}
		world.setFaction("Monster")
		local model = world.addLocalMonster({
			monsterId = o.monsterId or AIR,
			position = o.position or Vector3.new(0, BASE_Y + 30, 0),
		})
		if o.alive ~= false then
			world.setAlive(true)
		end
		return model
	end

	-- 서버가 이륙을 허가한 것처럼(속도 → 기준 높이 → 비행 비트)
	local function takeoff(world, model, speed)
		world.setFlight(model, { flying = true, speed = speed or SPEED, baseY = BASE_Y })
	end

	local function flyingWorld(opts)
		local world = buildWorld(opts)
		local model = spawnMonster(world, opts)
		takeoff(world, model)
		return world, model
	end

	local function toggles(world)
		return world.firedServer(TOGGLE)
	end

	local function velocityOf(world)
		local constraint = world.liveInstances("LinearVelocity")[1]
		return constraint, constraint ~= nil and world.lastWrite(constraint, "VectorVelocity") or nil
	end

	-- 한 프레임 흘려 속도를 쓰게 한 뒤 VectorVelocity 를 돌려준다
	local function frame(world)
		world.step(0.1)
		local _, velocity = velocityOf(world)
		return velocity
	end

	local function constraintCount(world)
		return world.liveCount("LinearVelocity") + world.liveCount("AlignOrientation") + world.liveCount("Attachment")
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	t.describe("토글 입력(PC): 전환 키는 Monster.ToggleFlight(인자 없음) 하나", function()
		t.test(
			"살아 있는 항공형 괴수가 F 를 누르면 인자 없이 한 번 보낸다. 다른 키는 아무 일도 없다",
			function()
				local world = buildWorld()
				spawnMonster(world)
				world.key("G")
				world.key("Space")
				expect(#toggles(world)).toBe(0)
				world.key("F")
				local calls = toggles(world)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"전환 쿨다운(Config.Monster.Flight.ToggleCooldown) 안에는 다시 보내지 않고 끝나면 보낸다",
			function()
				local world = buildWorld()
				spawnMonster(world)
				world.key("F")
				world.step(COOLDOWN * 0.5)
				world.key("F")
				expect(#toggles(world)).toBe(1)
				world.step(COOLDOWN * 0.5 + 0.05)
				world.key("F")
				expect(#toggles(world)).toBe(2)
			end
		)

		t.test(
			"로컬 쿨다운은 서버 ToggleCooldown 보다 여유(Client.ToggleCooldownMargin)만큼 길다: 서버 쿨다운 직후에는 아직 보내지 않는다",
			function()
				local world = buildWorld()
				spawnMonster(world)
				world.key("F")
				world.step(FlightConfig.ToggleCooldown + FlightConfig.Client.ToggleCooldownMargin * 0.5)
				world.key("F")
				expect(#toggles(world)).toBe(1)
				world.step(FlightConfig.Client.ToggleCooldownMargin * 0.5 + 0.05)
				world.key("F")
				expect(#toggles(world)).toBe(2)
			end
		)

		t.test(
			"무시하는 경우: 처리된 입력·채팅 중·인간·육지/바다형·죽음·부활 대기·Enabled 끔",
			function()
				local function press(world)
					world.key("F")
					return #toggles(world)
				end
				-- 처리된 입력 / 채팅 입력 중
				local world = buildWorld()
				spawnMonster(world)
				world.key("F", true)
				world.input.focusTextBox({ Name = "Chat" })
				world.key("F")
				expect(#toggles(world)).toBe(0)
				world.input.focusTextBox(nil)
				expect(press(world)).toBe(1) -- 대조: 막은 것이 없으면 보낸다
				-- 인간 진영·진영 미선택
				world = buildWorld()
				world.setFaction("Military")
				world.addLocalCharacter({})
				world.setAlive(true)
				expect(press(world)).toBe(0)
				-- 육지형
				world = buildWorld()
				spawnMonster(world, { monsterId = LAND })
				expect(press(world)).toBe(0)
				-- 죽음(스폰 단계 Dead)
				world = buildWorld()
				spawnMonster(world, { alive = false })
				expect(press(world)).toBe(0)
				world.setAlive(true)
				expect(press(world)).toBe(1) -- 대조: 살아나면 보낸다
				-- Config.Monster.Flight.Enabled = false
				world = buildWorld({
					config = function(config)
						config.Monster.Flight.Enabled = false
					end,
				})
				spawnMonster(world)
				expect(press(world)).toBe(0)
			end
		)
	end)

	t.describe("비행 제약: 서버가 MonsterFlying 을 켜면 만들고 끄면 파괴한다", function()
		t.test(
			"이륙: Attachment·LinearVelocity·AlignOrientation 을 루트에 붙이고 속성은 Config 값, PlatformStand 켬·AutoRotate 끔",
			function()
				local world, model = flyingWorld()
				local root = model.PrimaryPart
				local client = FlightConfig.Client
				expect(constraintCount(world)).toBe(3)
				local attachment = world.liveInstances("Attachment")[1]
				local velocity = world.liveInstances("LinearVelocity")[1]
				local align = world.liveInstances("AlignOrientation")[1]
				expect(attachment.Name).toBe("FlightAttachment")
				expect(attachment.Parent == root).toBe(true)
				expect(velocity.Parent == root).toBe(true)
				expect(velocity.Attachment0 == attachment).toBe(true)
				expect(velocity.RelativeTo).toBe("ActuatorRelativeTo.World")
				expect(velocity.VelocityConstraintMode).toBe("VelocityConstraintMode.Vector")
				expect(velocity.ForceLimitMode).toBe("ForceLimitMode.Magnitude")
				expect(velocity.MaxForce).toBe(client.VelocityMaxForce)
				near(velocity.VectorVelocity, 0, 0, 0)
				expect(align.Parent == root).toBe(true)
				expect(align.Attachment0 == attachment).toBe(true)
				expect(align.Mode).toBe("OrientationAlignmentMode.OneAttachment")
				expect(align.RigidityEnabled).toBe(false)
				expect(align.MaxTorque).toBe(client.AlignMaxTorque)
				expect(align.Responsiveness).toBe(client.AlignResponsiveness)
				near(align.CFrame.LookVector, 0, 0, -1) -- 처음에는 카메라가 보는 수평 방향
				local humanoid = world.localHumanoid()
				expect(humanoid.PlatformStand).toBe(true)
				expect(humanoid.AutoRotate).toBe(false)
				expect(world.heartbeatCount()).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"속성을 다 정한 뒤 Parent 를 지정한다(제약이 부모에 붙는 순간 완성되어 있다)",
			function()
				local world = flyingWorld()
				for _, className in { "LinearVelocity", "AlignOrientation", "Attachment" } do
					local instance = world.liveInstances(className)[1]
					local writes = world.writesOf(instance)
					expect(writes[#writes].Name).toBe("Parent")
				end
			end
		)

		t.test(
			"착륙(MonsterFlying = false): 제약 전부 파괴·Humanoid 원래 값 복원·Heartbeat 끊김",
			function()
				local world, model = flyingWorld()
				world.setFlight(model, { flying = false })
				expect(constraintCount(world)).toBe(0)
				local humanoid = world.localHumanoid()
				expect(humanoid.PlatformStand).toBe(false)
				expect(humanoid.AutoRotate).toBe(true)
				expect(world.heartbeatCount()).toBe(0)
				noProblems(world)
			end
		)

		t.test(
			"Humanoid 의 원래 값을 저장했다가 되돌린다(원래 PlatformStand 가 켜져 있었다면 켜진 채로)",
			function()
				local world = buildWorld()
				local model = spawnMonster(world)
				local humanoid = world.localHumanoid()
				world.silently(function()
					humanoid.PlatformStand = true
					humanoid.AutoRotate = false
				end)
				takeoff(world, model)
				world.setFlight(model, { flying = false })
				expect(humanoid.PlatformStand).toBe(true)
				expect(humanoid.AutoRotate).toBe(false)
			end
		)

		t.test(
			"멱등: 같은 상태가 다시 알려져도(속도·기준 높이 변경 포함) 제약을 다시 만들지 않는다. 다시 이륙하면 새로 만든다",
			function()
				local world, model = flyingWorld()
				world.setFlight(model, { flying = true, speed = 120, baseY = 25 })
				model:SetAttribute(ATTR.MonsterFlightSpeed, 130)
				expect(constraintCount(world)).toBe(3)
				expect(#world.createdInstances("LinearVelocity")).toBe(1)
				world.setFlight(model, { flying = false })
				takeoff(world, model)
				expect(#world.createdInstances("LinearVelocity")).toBe(2)
				expect(constraintCount(world)).toBe(3)
			end
		)

		t.test(
			"만들지 않는 경우: 비행 비트가 true 가 아님(문자열 등)·속도가 없거나 양수가 아니거나 유한하지 않음",
			function()
				local world = buildWorld()
				local model = spawnMonster(world)
				model:SetAttribute(ATTR.MonsterFlightSpeed, SPEED)
				world.setMonsterAttr(model, ATTR.MonsterFlying, "true")
				world.setMonsterAttr(model, ATTR.MonsterFlying, 1)
				expect(constraintCount(world)).toBe(0)
				world.setMonsterAttr(model, ATTR.MonsterFlying, true) -- 속도가 있어 만들어진다(대조)
				expect(constraintCount(world)).toBe(3)
				world.setFlight(model, { flying = false })
				for _, speed in { 0, -5, 0 / 0, math.huge, "fast" } do
					model:SetAttribute(ATTR.MonsterFlightSpeed, speed)
					world.setMonsterAttr(model, ATTR.MonsterFlying, true)
					expect(constraintCount(world)).toBe(0)
					world.setMonsterAttr(model, ATTR.MonsterFlying, false)
				end
				-- 속도 Attribute 가 없는 몸
				local other = buildWorld()
				local body = spawnMonster(other)
				other.setMonsterAttr(body, ATTR.MonsterFlying, true)
				expect(constraintCount(other)).toBe(0)
				other.setMonsterAttr(body, ATTR.MonsterFlightSpeed, SPEED) -- 속도가 나중에 오면 그때 만든다
				expect(constraintCount(other)).toBe(3)
			end
		)

		t.test(
			"만들지 않는 경우: 살아 있지 않음·괴수 진영이 아님·괴수 몸이 아님",
			function()
				local world = buildWorld()
				local model = spawnMonster(world, { alive = false })
				takeoff(world, model)
				expect(constraintCount(world)).toBe(0)
				world.setAlive(true) -- 살아나면(스폰 단계 Alive) 이미 켜진 비행 비트를 따라 만든다
				expect(constraintCount(world)).toBe(3)
				world.setFaction("Military")
				expect(constraintCount(world)).toBe(0)
				world.setFaction("Monster")
				expect(constraintCount(world)).toBe(3)
				world.setMonsterAttr(model, ATTR.MonsterId, nil)
				expect(constraintCount(world)).toBe(0)
			end
		)
	end)

	t.describe("정리: 사망·진영 전환·스폰 단계·캐릭터 교체·플레이어 퇴장", function()
		t.test("사망(Humanoid.Died)하면 제약을 전부 파괴하고 Heartbeat 도 끊는다", function()
			local world = flyingWorld()
			world.killHumanoid(world.localHumanoid())
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			noProblems(world)
		end)

		t.test(
			"Died 이벤트가 없이 체력만 0 이 되어도 다음 프레임 안전장치가 정리한다",
			function()
				local world = flyingWorld()
				local humanoid = world.localHumanoid()
				world.silently(function()
					humanoid.Health = 0
				end)
				world.step(0.1)
				expect(constraintCount(world)).toBe(0)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test("스폰 단계가 Alive 가 아니게 되면(Dead) 정리한다", function()
			local world = flyingWorld()
			world.setAlive(false)
			expect(constraintCount(world)).toBe(0)
		end)

		t.test("진영이 바뀌면(괴수 → 인간) 정리한다", function()
			local world = flyingWorld()
			world.setFaction("Civilian")
			expect(constraintCount(world)).toBe(0)
			expect(world.localHumanoid().PlatformStand).toBe(false)
		end)

		t.test(
			"캐릭터가 교체되면 옛 제약을 파괴한다. 새 몸이 이미 비행 중이면 새 루트에 만든다",
			function()
				local world, old = flyingWorld()
				local replacement = world.addLocalMonster({ monsterId = AIR, position = Vector3.new(500, 80, 0) })
				world.setAlive(true)
				expect(constraintCount(world)).toBe(0) -- 새 몸은 아직 비행 중이 아니다
				expect(world.isDestroyed(world.createdInstances("LinearVelocity")[1])).toBe(true)
				takeoff(world, replacement)
				expect(constraintCount(world)).toBe(3)
				expect(world.liveInstances("Attachment")[1].Parent == replacement.PrimaryPart).toBe(true)
				world.removeMonster(replacement) -- 몸이 사라진다(Player.Character = nil)
				expect(constraintCount(world)).toBe(0)
				expect(old ~= nil).toBe(true)
				noProblems(world)
			end
		)

		t.test("플레이어가 사라지면(Destroying) 제약·Heartbeat·연결을 모두 정리한다", function()
			local world = flyingWorld()
			world.player.Destroying:Fire()
			world.flush()
			expect(constraintCount(world)).toBe(0)
			expect(world.heartbeatCount()).toBe(0)
			expect(world.localHumanoid().PlatformStand).toBe(false)
			noProblems(world)
		end)
	end)

	t.describe("매 프레임 목표 속도(Humanoid.MoveDirection + 상승/하강 입력)", function()
		t.test(
			"MoveDirection × 비행 속도(Attr.MonsterFlightSpeed) = 월드 기준 수평 속도. 입력이 없으면 0",
			function()
				local world = flyingWorld()
				near(frame(world), 0, 0, 0)
				world.setMoveDirection(Vector3.new(0, 0, -1))
				near(frame(world), 0, 0, -SPEED)
				world.setMoveDirection(Vector3.new(0.6, 0, 0.8))
				near(frame(world), 0.6 * SPEED, 0, 0.8 * SPEED)
			end
		)

		t.test(
			"대각선이 빨라지지 않는다(길이 1 초과는 정규화), 속도는 Config.Monster.Flight.MaxSpeed 를 넘지 않는다",
			function()
				local world, model = flyingWorld()
				world.setMoveDirection(Vector3.new(1, 0, 1))
				local velocity = frame(world)
				expect(math.sqrt(velocity.X ^ 2 + velocity.Z ^ 2)).toBeNear(SPEED, 1e-6)
				world.setMoveDirection(Vector3.new(0, 0, -1))
				model:SetAttribute(ATTR.MonsterFlightSpeed, MAX_SPEED * 3)
				near(frame(world), 0, 0, -MAX_SPEED)
			end
		)

		t.test(
			"Space 를 누르는 동안 상승(VerticalSpeed), Descend 키(LeftControl)는 하강, 둘 다 누르면 0, 떼면 멈춘다",
			function()
				local world = flyingWorld({ monsterId = "NonBio_Air_T1" })
				world.keyDown("Space")
				near(frame(world), 0, VERTICAL, 0)
				world.keyDown(FlightConfig.Keys.Descend)
				near(frame(world), 0, 0, 0)
				world.keyUp("Space")
				near(frame(world), 0, -VERTICAL, 0)
				world.keyUp(FlightConfig.Keys.Descend)
				near(frame(world), 0, 0, 0)
			end
		)

		t.test("채팅 입력 중에는 상승·하강 키를 무시한다", function()
			local world = flyingWorld()
			world.keyDown("Space")
			world.input.focusTextBox({ Name = "Chat" })
			near(frame(world), 0, 0, 0)
			world.input.focusTextBox(nil)
			near(frame(world), 0, VERTICAL, 0)
		end)

		t.test("스카이만타와 변이체의 Ctrl은 하강 대신 커서 안내에 표시된다", function()
			for _, id in { "Bio_Air_T1", "Bio_Air_T2" } do
				local world = flyingWorld({ monsterId = id })
				world.keyDown("LeftControl")
				near(frame(world), 0, 0, 0)
				expect(world.get("FlightHud", "Hint").Text:find("커서", 1, true) ~= nil).toBe(true)
			end
		end)

		t.test(
			"고도 제한: 기준 높이 + MaxAltitude 에서는 상승이 멈추고 하강은 된다(그 아래는 상승 가능)",
			function()
				local world, model = flyingWorld({ monsterId = "NonBio_Air_T1" })
				world.keyDown("Space")
				world.moveModel(model, Vector3.new(0, BASE_Y + MAX_ALTITUDE - 1, 0))
				near(frame(world), 0, VERTICAL, 0)
				world.moveModel(model, Vector3.new(0, BASE_Y + MAX_ALTITUDE, 0))
				near(frame(world), 0, 0, 0)
				world.keyUp("Space")
				world.keyDown(FlightConfig.Keys.Descend)
				near(frame(world), 0, -VERTICAL, 0)
			end
		)

		t.test("기준 높이를 모르면(Attribute 없음) 고도 제한은 없다", function()
			local world = buildWorld()
			local model = spawnMonster(world, { position = Vector3.new(0, 5000, 0) })
			world.setFlight(model, { flying = true, speed = SPEED })
			world.keyDown("Space")
			near(frame(world), 0, VERTICAL, 0)
		end)

		t.test(
			"속도를 단순 적분하면 몸이 입력 방향으로 간다(비행 비트가 꺼지면 더는 움직이지 않는다)",
			function()
				local world, model = flyingWorld()
				local start = model:GetPivot().Position
				world.setMoveDirection(Vector3.new(0, 0, -1))
				world.step(0.1)
				near(world.integrateFlight(model, 1), start.X, start.Y, start.Z - SPEED)
				world.setFlight(model, { flying = false })
				world.step(0.1)
				local stopped = world.integrateFlight(model, 1)
				near(stopped, start.X, start.Y, start.Z - SPEED)
			end
		)

		t.test("비행 중이 아닐 때는 속도를 쓰지 않는다(매 프레임 쓰기 없음)", function()
			local world, model = flyingWorld()
			local velocity = world.liveInstances("LinearVelocity")[1]
			world.step(0.3)
			local count = #world.writesOf(velocity, "VectorVelocity")
			expect(count >= 3).toBe(true)
			world.setFlight(model, { flying = false })
			world.step(0.5)
			expect(#world.writesOf(velocity, "VectorVelocity")).toBe(count)
		end)
	end)

	t.describe("몸은 카메라가 보는 수평 방향을 향한다", function()
		local function lookOf(world)
			return world.liveInstances("AlignOrientation")[1].CFrame.LookVector
		end

		t.test(
			"카메라 시선의 수평 성분으로 AlignOrientation.CFrame 을 정한다(위아래는 무시)",
			function()
				local world = flyingWorld()
				world.aimCamera(Vector3.new(1, 0.5, 0))
				world.step(0.1)
				near(lookOf(world), 1, 0, 0)
				world.aimCamera(Vector3.new(0, -0.5, 1))
				world.step(0.1)
				near(lookOf(world), 0, 0, 1)
			end
		)

		t.test(
			"카메라가 거의 수직이면(수평 성분 < MinFlatLength) 이전 방향을 유지한다",
			function()
				local world = flyingWorld()
				world.aimCamera(Vector3.new(1, 0, 0))
				world.step(0.1)
				world.aimCamera(Vector3.new(0.001, -1, 0.001))
				world.step(0.1)
				near(lookOf(world), 1, 0, 0)
			end
		)
	end)

	t.describe("모바일(터치) 전환 버튼과 상승·하강 버튼", function()
		t.test(
			"전환 버튼을 누르면 Monster.ToggleFlight 를 보내고, 쿨다운 안에는 다시 보내지 않는다",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				spawnMonster(world)
				local button = world.get("FlightHud", "ToggleButton")
				world.click(button)
				expect(#toggles(world)).toBe(1)
				expect(toggles(world)[1].args.n).toBe(0)
				world.click(button)
				expect(#toggles(world)).toBe(1)
				world.step(COOLDOWN + 0.05)
				world.click(button)
				expect(#toggles(world)).toBe(2)
			end
		)

		t.test("항공형이 아니면 전환 버튼은 보이지 않고 눌러도 보내지 않는다", function()
			local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
			spawnMonster(world, { monsterId = LAND })
			world.click(world.get("FlightHud", "ToggleButton"))
			expect(#toggles(world)).toBe(0)
		end)

		t.test(
			"상승·하강 버튼을 누르고 있는 동안 VerticalSpeed, 떼면 0, 착륙하면 눌림도 풀린다",
			function()
				local world, model = flyingWorld({ touchOnly = true, screen = { 844, 390 } })
				local view = world.controllers.FlightController.getView()
				local View = world.loadClient("Ui/FlightHudView")
				local finger = { UserInputType = world.Enum.UserInputType.Touch }
				View.HoldInputBegan(view, "Ascend", finger)
				near(frame(world), 0, VERTICAL, 0)
				View.HoldInputEnded(view, finger)
				near(frame(world), 0, 0, 0)
				local other = { UserInputType = world.Enum.UserInputType.Touch }
				View.HoldInputBegan(view, "Descend", other)
				near(frame(world), 0, -VERTICAL, 0)
				world.setFlight(model, { flying = false })
				world.setFlight(model, { flying = true })
				near(frame(world), 0, 0, 0) -- 이전 비행의 눌림이 남지 않는다
			end
		)
	end)

	t.describe("연결 수·대기", function()
		t.test(
			"Heartbeat 는 비행 제약이 있는 동안만 하나, 나머지는 이벤트로만 일한다",
			function()
				local world = buildWorld()
				local model = spawnMonster(world)
				expect(world.heartbeatCount()).toBe(0)
				takeoff(world, model)
				expect(world.heartbeatCount()).toBe(1)
				world.setFlight(model, { flying = true, speed = 90 })
				expect(world.heartbeatCount()).toBe(1)
				world.setFlight(model, { flying = false })
				expect(world.heartbeatCount()).toBe(0)
				world.step(1)
				expect(world.heartbeatCount()).toBe(0)
			end
		)

		t.test(
			"Init 은 대기하지 않는다: PlayerGui 가 없어도 Init 은 끝나고 Start 가 View 를 만든다",
			function()
				local world = ClientWorld.new({
					controllers = { "FlightController" },
					detectflight = true,
					noPlayerGui = true,
				})
				world.init()
				expect(world.controllers.FlightController.getView()).toBeNil()
				world.playerGui.Parent = world.player
				world.start()
				world.step(0.5)
				expect(world.controllers.FlightController.getView() ~= nil).toBe(true)
			end
		)
	end)
end
