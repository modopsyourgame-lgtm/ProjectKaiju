--!nonstrict
-- D-394 플레어 클라이언트(Controllers/FlareController + Ui/FlareView + Ui/FlareFx + Logic/Flare) 시뮬레이션 스펙.
-- 사양(사용자 요청 2026-11-20): 키 하나(모바일 버튼)로 플레어를 쏜다. 남은 개수·재사용 대기를 화면에 표시. 밝은 주황빛 점들이 연기 꼬리를 남기며 아래로 떨어지다 2~3초 안에 사라진다. 동시 상한·오브젝트 풀.
-- 클라이언트는 표시와 요청만 한다: Flare.Launch 는 인자 없이 보낸다(서버가 개수·대기·효과를 정한다). 진짜 컨트롤러·View·FX·순수 규칙을 ClientWorld(opts.aircraft)의 가짜 세계에서 실행한다.
-- 확인하는 것: 전투기·폭격기 운전석(군)에서만 보임·키/버튼 → 요청(인자 없음, 대기 중·0 개·채팅·처리된 입력·다른 좌석/진영은 안 보냄)·문구(개수·대기·없음, PC/터치)·서버 Attribute 반영·
--   연출(밝은 주황 점·연기 꼬리·낙하·2~3초 안에 사라짐·풀 재사용·동시 상한·품질 배율·먼 연출 생략·이상한 이벤트 무시)·정리.
-- 가짜 세계 하나를 만드는 데 2초 넘게 걸려서(설정·모듈 읽기) 시험마다 세계를 새로 만들지 않고 한 시험 안에서 단계별로 확인한다(단계마다 무엇을 보는지 주석으로 적었다).
-- 확인하지 못하는 것: 실제 화면 모양·밝기·터치 감각·실제 서버 응답 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Strings = t.load("shared/Config/Strings")
	local FlareConfig = t.load("shared/Config/Flare")

	local GUI, BUTTON = "FlareHud", "FlareButton"
	local FIGHTER, BOMBER, HELI, TANK = "Mil_Fighter_T1", "Mil_Bomber_T1", "Mil_Heli_T1", "Mil_Tank_T1"
	local PATROL = "Mil_PatrolPlane_T1"
	local LAUNCH, LAUNCHED = Names.Remote.FlareLaunch, Names.Remote.FlareLaunched
	local COUNT, READY_AT = Names.Attr.FlareCount, Names.Attr.FlareReadyAt
	local FX = FlareConfig.Fx
	local TICK = 0.1
	local STR = Strings.Flare
	local KEY = FlareConfig.Key

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "FlareController" },
			aircraft = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
			config = o.config,
		})
		world.player.UserId = 7
		world.lookCamera(Vector3.new(0, 100, 20), Vector3.new(0, 100, -50))
		world.boot()
		world.addLocalHuman({ faction = o.faction or "Military", position = Vector3.new(0, 100, 0) })
		return world
	end

	local nextX = 0

	-- 항공기를 새로 놓고 앉는다(이전 기체는 그대로 두고 옆에 둔다). o.vehicleId · o.seat(기본 SeatDriver). 돌려주는 값: 모델
	local function board(world, o)
		o = o or {}
		nextX += 80
		local model, seats =
			world.addVehicleModel(o.vehicleId or FIGHTER, { position = Vector3.new(nextX % 800, 100, 0) })
		world.seatLocal(seats[o.seat or "SeatDriver"])
		world.step(TICK)
		return model, seats
	end

	local function button(world)
		return world.get(GUI, BUTTON)
	end

	local function visible(world)
		return button(world).Visible == true
	end

	local function controller(world)
		return world.controllers.FlareController
	end

	local function launches(world)
		return world.firedServer(LAUNCH)
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
	end

	local function fxParts(world)
		local folder = world.workspace:FindFirstChild(Names.Folder.FlareFx)
		return if folder ~= nil then folder:GetChildren() else {}
	end

	local function payload(position, velocity)
		return {
			Position = position or Vector3.new(0, 100, 0),
			Velocity = velocity or Vector3.new(0, 0, -150),
			ServerTime = 1,
		}
	end

	local function rgb(list)
		return { list[1], list[2], list[3] }
	end

	local function backgroundOf(instance)
		local c = instance.BackgroundColor3
		return { c.R, c.G, c.B }
	end

	-- 쿨다운이 끝나게 시간을 흘린다
	local function cooled(world)
		world.step(FlareConfig.Cooldown + 0.2)
	end

	t.describe("표시와 요청: 전투기·폭격기 운전석(군)에서만", function()
		t.test(
			"PC: 기종·좌석·진영·생사별로 보임/숨김이 바뀌고 키는 대상 기체에서만 요청을 보낸다",
			function()
				local world = buildWorld()
				-- (1) 앉기 전: 숨김, 키를 눌러도 아무것도 안 보낸다
				world.step(TICK)
				expect(visible(world)).toBe(false)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(0)
				-- (2) 전투기·폭격기 운전석: 보이고 키로 요청 한 번씩
				board(world, { vehicleId = FIGHTER })
				expect(visible(world)).toBe(true)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(1)
				world.unseatLocal()
				world.step(TICK)
				expect(visible(world)).toBe(false) -- 내리면 숨김
				board(world, { vehicleId = BOMBER })
				expect(visible(world)).toBe(true)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(2)
				-- (3) 대상이 아닌 좌석에서는 숨기고 키를 눌러도 보내지 않는다
				for _, case in
					{ { HELI, "SeatDriver" }, { TANK, "SeatDriver" }, { PATROL, "SeatDriver" }, { HELI, "SeatP1" } }
				do
					world.unseatLocal()
					board(world, { vehicleId = case[1], seat = case[2] })
					expect(visible(world)).toBe(false)
					world.input.tap(KEY)
					cooled(world)
				end
				expect(#launches(world)).toBe(2)
				-- (4) 민간 진영이 된 운전자는 숨김·요청 없음
				world.unseatLocal()
				board(world, { vehicleId = FIGHTER })
				expect(visible(world)).toBe(true)
				world.player:SetAttribute(Names.Attr.Faction, "Civilian")
				world.step(TICK)
				expect(visible(world)).toBe(false)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(2)
				world.player:SetAttribute(Names.Attr.Faction, "Military")
				-- (5) 죽으면 숨김·요청 없음
				world.step(TICK)
				expect(visible(world)).toBe(true)
				world.setAlive(false)
				world.step(TICK)
				expect(visible(world)).toBe(false)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(2)
				noProblems(world)
			end
		)

		t.test(
			"PC 문구와 색: 서버 Attribute 가 오기 전에는 가득, 개수·재사용 시각·0 개가 문구와 색에 반영된다",
			function()
				local world = buildWorld()
				local model = board(world)
				-- (1) 서버 값이 오기 전: 가득, 쏠 수 있는 색
				expect(button(world).Text).toBe(string.format(STR.PcReady, KEY, FlareConfig.Counts[FIGHTER]))
				expect(backgroundOf(button(world))).toEqual(rgb(FlareConfig.Ui.Color))
				-- (2) 개수가 서버 값으로 바뀐다
				world.setVehicleAttr(model, COUNT, 3)
				world.step(TICK)
				expect(button(world).Text).toBe(string.format(STR.PcReady, KEY, 3))
				-- (3) 재사용 대기: 남은 초가 문구에 보이고 색이 바뀐다
				world.setVehicleAttr(model, READY_AT, world.serverTime() + 1.2)
				world.step(TICK)
				expect(button(world).Text).toBe(string.format(STR.PcCooling, KEY, 3, 1.1))
				expect(backgroundOf(button(world))).toEqual(rgb(FlareConfig.Ui.CoolingColor))
				-- (4) 대기가 끝나면 다시 쏠 수 있는 문구·색
				world.step(1.5)
				expect(button(world).Text).toBe(string.format(STR.PcReady, KEY, 3))
				expect(backgroundOf(button(world))).toEqual(rgb(FlareConfig.Ui.Color))
				-- (5) 0 개: '없음' 문구와 색, 키를 눌러도 요청하지 않는다. 서버가 가득 채우면(재보급) 다시 보낸다
				world.setVehicleAttr(model, COUNT, 0)
				world.step(TICK)
				expect(button(world).Text).toBe(string.format(STR.PcEmpty, KEY))
				expect(backgroundOf(button(world))).toEqual(rgb(FlareConfig.Ui.EmptyColor))
				world.input.tap(KEY)
				expect(#launches(world)).toBe(0)
				world.setVehicleAttr(model, COUNT, FlareConfig.Counts[FIGHTER])
				world.step(TICK)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(1)
				noProblems(world)
			end
		)

		t.test(
			"PC 키·알약: 요청은 인자가 없고 대기 중 연타는 보내지 않으며 처리된 입력·글자 입력·다른 키는 무시한다. 알약도 눌러서 쏜다",
			function()
				local world = buildWorld()
				board(world)
				-- 무시되는 입력들
				world.input.tap(KEY, true)
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.input.tap(KEY)
				world.input.focusTextBox(nil)
				world.input.tap("V")
				world.input.tap("Z")
				expect(#launches(world)).toBe(0)
				-- 정상: 요청 한 번(인자 0 개), 곧바로 재사용 대기 문구
				world.input.tap(KEY)
				expect(#launches(world)).toBe(1)
				expect(launches(world)[1].args.n).toBe(0)
				expect(controller(world).getState().Sent).toBe(1)
				expect(button(world).Text).toBe(
					string.format(STR.PcCooling, KEY, FlareConfig.Counts[FIGHTER], FlareConfig.Cooldown)
				)
				-- 대기 중 연타는 보내지 않는다
				world.input.tap(KEY)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(1)
				-- 서버가 Attribute 를 안 바꿔도 로컬 대기가 끝나면 다시 보낸다
				cooled(world)
				world.input.tap(KEY)
				expect(#launches(world)).toBe(2)
				-- PC 알약도 눌러서 쏠 수 있다(대기가 끝난 뒤). 알약은 화면 안·44px 이상에 놓인다
				cooled(world)
				world.pressButton(button(world))
				expect(#launches(world)).toBe(3)
				local b = button(world)
				expect(b.Position.XOffset >= 0 and b.Position.YOffset >= 0).toBe(true)
				expect(b.Position.XOffset + b.Size.XOffset <= 1280).toBe(true)
				expect(b.Position.YOffset + b.Size.YOffset <= 720).toBe(true)
				expect(math.min(b.Size.XOffset, b.Size.YOffset) >= 44).toBe(true)
				noProblems(world)
			end
		)

		t.test(
			"터치: 키 이름 없는 문구, 버튼으로 같은 요청, 화면 크기가 바뀌어도 화면 안·44px 이상(5개 화면의 겹침 0 은 HUD 점검이 지킨다)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				board(world, { vehicleId = BOMBER })
				expect(button(world).Text).toBe(string.format(STR.TouchReady, FlareConfig.Counts[BOMBER]))
				world.pressButton(button(world))
				expect(#launches(world)).toBe(1)
				expect(launches(world)[1].args.n).toBe(0)
				for _, size in { { 844, 390 }, { 360, 640 } } do
					world.setViewport(size[1], size[2])
					world.step(TICK)
					local b = button(world)
					expect(b.Position.XOffset >= 0 and b.Position.YOffset >= 0).toBe(true)
					expect(b.Position.XOffset + b.Size.XOffset <= size[1]).toBe(true)
					expect(b.Position.YOffset + b.Size.YOffset <= size[2]).toBe(true)
					expect(math.min(b.Size.XOffset, b.Size.YOffset) >= 44).toBe(true)
				end
				noProblems(world)
			end
		)
	end)

	t.describe("연출: 밝은 주황 점 · 연기 꼬리 · 2~3초 · 풀 · 상한", function()
		t.test(
			"서버 이벤트 한 번에 PerLaunch 개의 점이 뜨고 떨어지다 3초 안에 사라져 풀로 돌아간다",
			function()
				local world = buildWorld()
				board(world)
				-- (1) 점의 모습: 주황 Neon 구, 연기 꼬리, 둘레 빛, 충돌·조준 레이에 걸리지 않는다
				world.fire(LAUNCHED, payload(Vector3.new(0, 100, 0), Vector3.new(0, 0, 0)))
				local parts = fxParts(world)
				expect(#parts).toBe(FX.PerLaunch)
				expect(controller(world).getState().Launches).toBe(1)
				for _, part in parts do
					expect(part.Material).toBe("Material.Neon") -- 가짜 Enum 은 "종류.항목" 문자열이다
					expect(part.Anchored).toBe(true)
					expect(part.CanCollide).toBe(false)
					expect(part.CanQuery).toBe(false)
					expect(part.Color.R).toBe(FX.Color[1])
					expect(part.Color.G).toBe(FX.Color[2])
					expect(part.Color.B).toBe(FX.Color[3])
					expect(part:FindFirstChildOfClass("Trail").Enabled).toBe(true)
					expect(part:FindFirstChildOfClass("ParticleEmitter").Enabled).toBe(true)
					expect(part:FindFirstChildOfClass("PointLight").Range).toBe(FX.Light.Range)
				end
				-- (2) 1초 뒤: 모두 아래로 떨어졌고 서로 흩어졌다
				local startY = parts[1].CFrame.Position.Y
				world.step(1)
				local xs = {}
				for _, part in parts do
					expect(part.CFrame.Position.Y).toBeLessThan(startY - FX.DownSpeed * 0.5)
					table.insert(xs, part.CFrame.Position.X)
				end
				table.sort(xs)
				expect(xs[#xs] - xs[1]).toBeGreaterThan(0.1)
				-- (3) 1초에는 아직 모두 떠 있고 꼬리도 만들고 있다(수명은 LifetimeMin 이상이고 꼬리는 수명 끝 TailSeconds 전에 꺼진다). 점마다 수명이 난수라 시각을 고정해서 본다
				expect(controller(world).getState().FxActive).toBe(FX.PerLaunch)
				for _, part in fxParts(world) do
					expect(part:FindFirstChildOfClass("Trail").Enabled).toBe(true)
				end
				-- (4) 수명 끝 가까이(LifetimeMax - 꼬리 시간)에 남아 있는 점은 꼬리를 더 만들지 않는다(점이 사라질 때 꼬리가 뚝 끊기지 않게)
				local tail = math.max(FX.Smoke.Seconds, FX.Smoke.Particle.Lifetime)
				world.step(FX.LifetimeMax - tail + 0.05 - 1)
				for _, part in fxParts(world) do
					expect(part:FindFirstChildOfClass("Trail").Enabled).toBe(false)
				end
				-- LifetimeMax(3초) 안에 모두 사라져 풀로 돌아가고 파트 수는 그대로다
				world.step(tail)
				local state = controller(world).getState()
				expect(state.FxActive).toBe(0)
				expect(#fxParts(world)).toBe(0)
				expect(state.FxPooled).toBe(FX.PerLaunch)
				-- (5) 두 번째 발사는 풀에서 꺼내 쓰고(새 파트를 만들지 않는다) 꼬리·불투명도는 처음 상태다
				local created = state.FxCreated
				expect(created).toBe(FX.PerLaunch)
				world.fire(LAUNCHED, payload())
				world.step(TICK)
				expect(controller(world).getState().FxCreated).toBe(created)
				expect(#fxParts(world)).toBe(FX.PerLaunch)
				for _, part in fxParts(world) do
					expect(part.Transparency).toBe(FX.Transparency)
					expect(part:FindFirstChildOfClass("Trail").Enabled).toBe(true)
				end
				noProblems(world)
				-- (6) 컨트롤러를 정리하면(플레이어가 나가면) 화면과 연출 폴더가 사라진다
				world.player.Destroying:Fire()
				expect(world.workspace:FindFirstChild(Names.Folder.FlareFx)).toBeNil()
				expect(world.gui(GUI)).toBeNil()
			end
		)

		t.test(
			"동시 점 수 상한·먼 연출 생략·이상한 이벤트 무시·앉지 않은 구경꾼도 본다",
			function()
				local world = buildWorld()
				-- (1) 앉지 않은 상태(다른 기체가 쏜 연출을 구경)에서도 보인다
				world.step(TICK)
				world.fire(LAUNCHED, payload())
				expect(#fxParts(world)).toBe(FX.PerLaunch)
				-- (2) 20 번 몰아서 쏘아도 MaxActive 를 넘지 않고, 새 파트는 상한 + 한 번 분량 이상 만들지 않는다
				for _ = 1, 20 do
					world.fire(LAUNCHED, payload())
				end
				local state = controller(world).getState()
				expect(state.FxActive).toBe(FX.MaxActive)
				expect(#fxParts(world)).toBe(FX.MaxActive)
				expect(state.FxCreated).toBeLessThanOrEqual(FX.MaxActive + FX.PerLaunch)
				world.step(FX.LifetimeMax + 0.5)
				state = controller(world).getState()
				expect(state.FxActive).toBe(0)
				expect(state.FxPooled).toBeLessThanOrEqual(FX.PoolMax)
				-- (3) 카메라에서 LodDistance 보다 멀면 만들지 않는다
				world.fire(LAUNCHED, payload(Vector3.new(FX.LodDistance + 200, 100, 0)))
				expect(#fxParts(world)).toBe(0)
				world.fire(LAUNCHED, payload(Vector3.new(FX.LodDistance - 200, 100, 0)))
				expect(#fxParts(world)).toBe(FX.PerLaunch)
				world.step(FX.LifetimeMax + 0.5)
				-- (4) 모양이 이상한 이벤트는 오류 없이 버린다(연출 수 그대로)
				local launchesBefore = controller(world).getState().Launches
				world.fire(LAUNCHED, nil)
				world.fire(LAUNCHED, 5)
				world.fire(LAUNCHED, {})
				world.fire(LAUNCHED, { Position = "x", Velocity = Vector3.new(0, 0, 0) })
				world.fire(LAUNCHED, { Position = Vector3.new(0 / 0, 0, 0), Velocity = Vector3.new(0, 0, 0) })
				world.fire(LAUNCHED, { Position = Vector3.new(0, 100, 0), Velocity = Vector3.new(math.huge, 0, 0) })
				expect(#fxParts(world)).toBe(0)
				expect(controller(world).getState().Launches).toBe(launchesBefore)
				noProblems(world)
			end
		)

		t.test("FlareFx 단독: 품질 배율·입자 끄기·난수 주입·정리", function()
			local world = buildWorld()
			local FlareFx = world.loadClient("Ui/FlareFx")
			local function half(base)
				return math.floor(base / 2)
			end
			local function fixed()
				return 0.5
			end
			-- (1) 품질 프리셋 배율이 상한에 곱해진다
			local fx = FlareFx.new({ Config = world.config, EffectCap = half, Random = fixed })
			for _ = 1, 20 do
				fx:Launch(Vector3.new(0, 100, 0), Vector3.new(0, 0, 0))
			end
			expect(fx:Active()).toBe(math.floor(FX.MaxActive / 2))
			fx:Destroy()
			-- (2) 품질이 낮으면(EffectCapScale < ParticleMinScale) 입자는 끄고 꼬리만 쓴다
			local low = FlareFx.new({
				Config = world.config,
				EffectCap = function(base)
					return base * 0.5
				end,
				Random = fixed,
			})
			low:Launch(Vector3.new(0, 100, 0), Vector3.new(0, 0, 0))
			for _, part in world.workspace:FindFirstChild(Names.Folder.FlareFx):GetChildren() do
				expect(part:FindFirstChildOfClass("Trail").Enabled).toBe(true)
				expect(part:FindFirstChildOfClass("ParticleEmitter").Enabled).toBe(false)
			end
			low:Destroy()
			-- (3) 난수를 주입하면 결정적이다: 난수 0 이면 수명 = LifetimeMin
			local det = FlareFx.new({
				Config = world.config,
				Random = function()
					return 0
				end,
			})
			det:Launch(Vector3.new(0, 100, 0), Vector3.new(0, 0, 0))
			expect(det:Step(FX.LifetimeMin - 0.01)).toBe(true)
			expect(det:Step(0.02)).toBe(false)
			-- (4) 정리하면 폴더와 파트가 모두 사라지고 이후 호출은 무시된다
			expect(world.workspace:FindFirstChild(Names.Folder.FlareFx)).never.toBeNil()
			det:Destroy()
			expect(world.workspace:FindFirstChild(Names.Folder.FlareFx)).toBeNil()
			expect(det:Launch(Vector3.new(0, 100, 0), Vector3.new(0, 0, 0))).toBe(0)
		end)
	end)
end
