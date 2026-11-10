--!nonstrict
-- 10b단계 건설 모드의 로컬 고스트·설치·철거 요청(Controllers/BuildController + Ui/BuildGhostView) 시뮬레이션 스펙. 계약: docs/stages/stage-10b.md §3.9·§6·§9, 결정 D-277.
-- 사양: "서버 권한: 건설은 서버에서만 확정한다." "3D 디자인 추측 금지(회색 박스)." "PC 와 모바일 모두 지원."
-- 확인하는 것: 고스트(회색 반투명 박스, 크기 = Config.Build.Structures[종류].Footprint)의 위치(PC 마우스 조준 점 / 터치 앞 GhostForward)·색(설치 가능·지면 없음·물·경사)·회전(T 키·막대 버튼, YawStep 단위)·
--   설치 요청(Build.Place 인자 = 종류·x·z·yaw 네 개뿐 — y·HP·소유자를 보내지 않는다)·빨간 자리는 서버에 보내지 않음·결과 메시지와 만료·요청 뒤 곧바로 재조회·응답 대기 중 중복 무시·통신 오류 → Error 문구·
--   철거 모드(Y: 조준한 내 건설물만 Build.Remove(id) 한 개 인자, 남의 것·없는 것은 보내지 않음)·모드 끝나면 고스트 숨김.
-- 확인하지 못하는 것: 실제 렌더링·실제 지면(가짜 평면)·터치 입력의 느낌 → PROGRESS.md 의 사용자 직접 확인 목록.
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")

return function(t)
	local Vector3 = MapWorld.Vector3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Build = t.load("shared/Config/Build")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")

	local GUI, OPEN_GUI = "BuildMenu", "BuildMenuOpen"
	local TEXT = Strings.Build
	local PLACE, REMOVE, GET_STATE = Names.Remote.BuildPlace, Names.Remote.BuildRemove, Names.Remote.BuildGetState
	local CLIENT = Build.Client
	local WALL = Build.Structures.Wall
	local STEP = CLIENT.GhostSnapSeconds + 0.01

	local function buildWorld(o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = { "BuildController" },
			build = true,
			screen = o.screen or { 1280, 720 },
			touchOnly = o.touchOnly,
		})
		world.player.UserId = 7
		world.boot()
		world.addLocalHuman({ faction = "Civilian", position = Vector3.new(0, 5, 0) })
		if o.ground ~= false then
			world.addPart(Vector3.new(0, -0.5, 0), Vector3.new(4000, 1, 4000), "Ground") -- 윗면 y = 0
		end
		return world
	end

	-- 카메라가 지면의 (x, z) 를 보게 한다(PC 마우스는 화면 가운데라 조준 점이 그 자리다)
	local function aimAt(world, x, z)
		world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(x, 0, z))
	end

	local function enter(world, kind)
		world.click(world.get(OPEN_GUI, "OpenButton"))
		world.click(world.get(GUI, "Row_" .. (kind or "Wall") .. ".Select"))
	end

	local function ghost(world)
		return world.workspace:FindFirstChild("BuildGhost")
	end

	local function ghostPosition(world)
		local position = ghost(world).CFrame.Position
		return position.X, position.Y, position.Z
	end

	local function controller(world)
		return world.controllers.BuildController
	end

	local function modeText(world)
		return world.get(OPEN_GUI, "ModeText")
	end

	local function colorIs(part, rgb)
		return part.Color.R == rgb[1] and part.Color.G == rgb[2] and part.Color.B == rgb[3]
	end

	local function noProblems(world)
		expect(world.errors[1]).toBeNil()
		expect(world.warns[1]).toBeNil()
		expect(world.logCount("Error", "")).toBe(0)
		expect(world.logCount("Warn", "")).toBe(0)
	end

	t.describe("고스트: 회색 반투명 박스", function()
		t.test(
			"건설 모드에 들어가면 보이고 크기는 Footprint(w, h, d)·지면 위 PivotHeight·충돌 없음·투명도는 Config",
			function()
				local world = buildWorld()
				expect(ghost(world)).toBeNil() -- 건설 모드 전에는 박스가 없다
				aimAt(world, 5, -8)
				enter(world, "Wall")
				local part = ghost(world)
				expect(part).never.toBeNil()
				expect(part.Size.X).toBe(WALL.Footprint.w)
				expect(part.Size.Y).toBe(WALL.Footprint.h)
				expect(part.Size.Z).toBe(WALL.Footprint.d)
				local x, y, z = ghostPosition(world)
				expect(x).toBeNear(5, 1e-6)
				expect(z).toBeNear(-8, 1e-6)
				expect(y).toBeNear(WALL.PivotHeight, 1e-6) -- 지면(y 0) + PivotHeight
				expect(part.Anchored).toBe(true)
				expect(part.CanCollide).toBe(false)
				expect(part.CanQuery).toBe(false) -- 조준 Raycast 에 끼지 않는다
				expect(part.CanTouch).toBe(false)
				expect(part.Transparency).toBe(Ui.BuildMenu.GhostTransparency)
				expect(colorIs(part, Ui.BuildMenu.GhostValidColor)).toBe(true)
				noProblems(world)
			end
		)

		t.test("종류마다 그 종류의 Footprint 로 보인다(감압판·트립와이어)", function()
			for _, kind in { "PressurePlate", "Tripwire" } do
				local world = buildWorld()
				enter(world, kind)
				local footprint = Build.Structures[kind].Footprint
				local size = ghost(world).Size
				expect({ size.X, size.Y, size.Z }).toEqual({ footprint.w, footprint.h, footprint.d })
				local _, y = ghostPosition(world)
				expect(y).toBeNear(Build.Structures[kind].PivotHeight, 1e-6)
			end
		end)

		t.test(
			"PC: 마우스 조준 지면 점에 놓이고, 조준이 움직이면 GhostSnapSeconds 마다 따라온다",
			function()
				local world = buildWorld()
				aimAt(world, 5, -8)
				enter(world, "Wall")
				aimAt(world, -6, -10)
				world.step(STEP)
				local x, _, z = ghostPosition(world)
				expect(x).toBeNear(-6, 1e-6)
				expect(z).toBeNear(-10, 1e-6)
			end
		)

		t.test(
			"PC: 조준 점이 MaxDistance 보다 멀면 플레이어 쪽으로 MaxDistance 에 맞춰 자른다",
			function()
				local world = buildWorld()
				aimAt(world, 0, -150)
				enter(world, "Wall")
				local x, _, z = ghostPosition(world)
				expect(x).toBeNear(0, 1e-6)
				expect(z).toBeNear(-Build.Place.MaxDistance, 1e-6)
			end
		)

		t.test(
			"터치: 조준 점이 없어도 카메라 앞 GhostForward 에 놓인다(마우스 조준을 쓰지 않는다)",
			function()
				local world = buildWorld({ touchOnly = true, screen = { 844, 390 } })
				aimAt(world, 20, -3) -- 터치는 화면 가운데 조준을 고스트 위치로 쓰지 않는다
				world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, 10, -50)) -- 수평으로 앞(-Z)을 본다
				enter(world, "Wall")
				local x, _, z = ghostPosition(world)
				expect(x).toBeNear(0, 1e-6)
				expect(z).toBeNear(-CLIENT.GhostForward, 1e-6)
			end
		)

		t.test("지면이 없으면 빨간색(설치 불가)이고 있으면 초록색이다", function()
			local world = buildWorld({ ground = false })
			enter(world, "Wall")
			expect(colorIs(ghost(world), Ui.BuildMenu.GhostInvalidColor)).toBe(true)
			expect(controller(world).getState().Ghost.Code).toBe("NoGround")
			world.addPart(Vector3.new(0, -0.5, 0), Vector3.new(4000, 1, 4000), "Ground")
			world.step(STEP)
			expect(colorIs(ghost(world), Ui.BuildMenu.GhostValidColor)).toBe(true)
			expect(controller(world).getState().Ghost.Code).toBe("Ok")
		end)

		t.test("물 위·가파른 경사는 빨간색이고 코드가 Water·Steep 이다", function()
			local world = buildWorld()
			local surface = { Material = "Material.Water", NormalY = 1 }
			world.setRaycastHandler(function(_origin, direction)
				if direction.X == 0 and direction.Z == 0 then -- 설치 지점 지면 Raycast(수직으로 아래)
					return {
						Instance = world.workspace:FindFirstChild("Ground"),
						Position = Vector3.new(0, 0, -12),
						Normal = Vector3.new(0, surface.NormalY, 0),
						Distance = 30,
						Material = surface.Material,
					}
				end
				return nil
			end)
			enter(world, "Wall")
			expect(controller(world).getState().Ghost.Code).toBe("Water")
			expect(colorIs(ghost(world), Ui.BuildMenu.GhostInvalidColor)).toBe(true)
			surface.Material = "Material.Plastic"
			surface.NormalY = Build.Place.MinNormalY - 0.1
			world.step(STEP)
			expect(controller(world).getState().Ghost.Code).toBe("Steep")
			surface.NormalY = Build.Place.MinNormalY
			world.step(STEP)
			expect(controller(world).getState().Ghost.Code).toBe("Ok") -- 경계값은 설치 가능(서버 BuildPlacement 와 같다)
		end)

		t.test("그 종류의 개수가 상한에 차면 고스트가 빨갛다(스냅샷의 개수)", function()
			local world = buildWorld()
			enter(world, "Wall")
			world.setBuildSnapshot(world.buildSnapshot({ Counts = { Wall = Build.Limits.PerPlayerKind.Wall } }))
			world.step(Build.Client.SnapshotPollSeconds + 0.3)
			expect(controller(world).getState().Ghost.Code).toBe("Full")
			expect(colorIs(ghost(world), Ui.BuildMenu.GhostInvalidColor)).toBe(true)
		end)

		t.test("건설 모드를 끝내거나 캐릭터가 없으면 고스트가 사라진다", function()
			local world = buildWorld()
			enter(world, "Wall")
			expect(controller(world).getGhostView():IsVisible()).toBe(true)
			world.key("F")
			expect(ghost(world)).toBeNil()
			expect(controller(world).getGhostView():IsVisible()).toBe(false)
			enter(world, "Wall")
			world.setAlive(false)
			expect(ghost(world)).toBeNil()
		end)
	end)

	t.describe("회전: T 키·막대 회전 버튼", function()
		t.test(
			"누를 때마다 YawStep 도 만큼 돌고 360 에서 0 으로 돌아온다. 고스트 방향도 따라간다",
			function()
				local world = buildWorld()
				enter(world, "Wall")
				expect(controller(world).getState().Yaw).toBe(0)
				world.key(CLIENT.RotateKey)
				expect(controller(world).getState().Yaw).toBe(Build.Place.YawStep)
				world.click(world.get(OPEN_GUI, "Mode_Rotate"))
				expect(controller(world).getState().Yaw).toBe(2 * Build.Place.YawStep)
				local steps = 360 / Build.Place.YawStep
				for _ = 1, steps - 2 do
					world.key("T")
				end
				expect(controller(world).getState().Yaw).toBe(0)
				world.key("T")
				expect(ghost(world).CFrame.LookVector.X).toBeNear(-math.sin(math.rad(Build.Place.YawStep)), 1e-6)
			end
		)

		t.test("건설 모드가 아니거나 철거 모드일 때는 돌지 않는다", function()
			local world = buildWorld()
			world.key("T")
			expect(controller(world).getState().Yaw).toBe(0)
			enter(world, "Wall")
			world.key("Y")
			world.key("T")
			expect(controller(world).getState().Yaw).toBe(0)
		end)
	end)

	t.describe("설치 요청: Build.Place(종류, x, z, yaw)", function()
		t.test(
			"C 키·막대 설치 버튼 모두 종류·x·z·yaw 네 인자만 보낸다(y·HP·소유자 없음)",
			function()
				for _, press in
					{
						function(world)
							world.key(CLIENT.PlaceKey)
						end,
						function(world)
							world.click(world.get(OPEN_GUI, "Mode_Place"))
						end,
					}
				do
					local world = buildWorld()
					aimAt(world, 5, -8)
					enter(world, "Wall")
					world.key("T")
					press(world)
					local calls = world.requestsTo(PLACE)
					expect(#calls).toBe(1)
					expect(calls[1].args.n).toBe(4)
					expect(calls[1].args[1]).toBe("Wall")
					expect(calls[1].args[2]).toBeNear(5, 1e-6)
					expect(calls[1].args[3]).toBeNear(-8, 1e-6)
					expect(calls[1].args[4]).toBe(Build.Place.YawStep)
					noProblems(world)
				end
			end
		)

		t.test(
			"성공하면 '설치했습니다' 를 막대 위에 보이고 곧바로 Build.GetState 를 다시 조회한다",
			function()
				local world = buildWorld()
				enter(world, "PressurePlate")
				local before = #world.requestsTo(GET_STATE)
				world.key("C")
				expect(modeText(world).Text).toBe(TEXT.OkPlaced)
				expect(modeText(world).Visible).toBe(true)
				expect(#world.requestsTo(GET_STATE)).toBe(before + 1)
				world.step(CLIENT.ResultClearSeconds + 0.2)
				expect(modeText(world).Text).toBe(
					string.format(TEXT.HintPc, TEXT.KeyNames.C, TEXT.KeyNames.T, TEXT.KeyNames.Y, TEXT.KeyNames.F)
				) -- 결과가 만료되면 조작 안내로 돌아온다
			end
		)

		t.test("서버가 거절하면 그 코드의 문구를 오류로 보인다(코드마다)", function()
			for _, code in { "Blocked", "KeepOut", "Cooldown", "TooFar" } do
				local world = buildWorld()
				enter(world, "Wall")
				world.setBuildPlaceResult(false, code)
				world.key("C")
				expect(modeText(world).Text).toBe(TEXT.Results[code])
			end
		end)

		t.test("모르는 코드·nil 응답(호출 제한)·통신 오류는 Error 문구다", function()
			local world = buildWorld()
			enter(world, "Wall")
			world.setBuildPlaceResult(false, "Nope")
			world.key("C")
			expect(modeText(world).Text).toBe(TEXT.Results.Error)
			world.server[PLACE] = function()
				return nil
			end
			world.step(CLIENT.ResultClearSeconds + 0.2)
			world.key("C")
			expect(modeText(world).Text).toBe(TEXT.Results.Error)
			world.server[PLACE] = function()
				error("연결 끊김")
			end
			world.step(CLIENT.ResultClearSeconds + 0.2)
			world.key("C")
			expect(modeText(world).Text).toBe(TEXT.Results.Error)
			expect(world.logCount("Warn", "건설 요청 실패")).toBe(1)
			expect(world.errors[1]).toBeNil()
		end)

		t.test("고스트가 빨간 자리는 서버에 보내지 않고 그 이유를 보인다", function()
			local world = buildWorld({ ground = false })
			enter(world, "Wall")
			world.key("C")
			expect(#world.requestsTo(PLACE)).toBe(0)
			expect(modeText(world).Text).toBe(TEXT.Results.NoGround)
		end)

		t.test(
			"응답을 기다리는 동안 다시 눌러도 요청은 하나이고, 응답 뒤에는 다시 보낼 수 있다",
			function()
				local world = buildWorld()
				enter(world, "Wall")
				world.server[PLACE] = function()
					return coroutine.yield(ClientWorld.PENDING)
				end
				world.key("C")
				expect(controller(world).getState().Busy).toBe(true)
				world.key("C")
				world.click(world.get(OPEN_GUI, "Mode_Place"))
				expect(#world.requestsTo(PLACE)).toBe(1)
				world.respond(true, "Ok", "B1")
				expect(controller(world).getState().Busy).toBe(false)
				expect(modeText(world).Text).toBe(TEXT.OkPlaced)
				world.server[PLACE] = nil
				world.step(1)
				world.key("C")
				expect(#world.requestsTo(PLACE)).toBe(2)
			end
		)

		t.test(
			"건설 모드가 아니거나 열기 버튼이 안 보이는 상태에서는 C 키가 아무것도 보내지 않는다",
			function()
				local world = buildWorld()
				world.key("C")
				expect(#world.requestsTo(PLACE)).toBe(0)
				enter(world, "Wall")
				world.setPhase("Dead")
				world.key("C")
				world.input.focusTextBox(world.newInstance("TextBox"))
				world.key("C")
				expect(#world.requestsTo(PLACE)).toBe(0)
			end
		)
	end)

	t.describe("철거 모드: Y 키·막대 철거 버튼", function()
		local function wallAhead(world, o)
			o = o or {}
			local model = world.addBuildModel({
				id = o.id or "B7",
				kind = "Wall",
				owner = o.owner,
				position = Vector3.new(0, WALL.PivotHeight, -10),
			})
			world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, WALL.PivotHeight, -10))
			return model
		end

		t.test(
			"Y → 철거 모드: 막대는 설치·철거·취소 세 버튼, 안내는 철거 안내 문구",
			function()
				local world = buildWorld()
				enter(world, "Wall")
				world.key(CLIENT.DemolishKey)
				expect(controller(world).getState().Demolish).toBe(true)
				expect(world.get(OPEN_GUI, "Mode_Rotate").Visible).toBe(false)
				for _, name in { "Place", "Demolish", "Cancel" } do
					expect(world.get(OPEN_GUI, "Mode_" .. name).Visible).toBe(true)
				end
				expect(modeText(world).Text).toBe(TEXT.DemolishHint)
				world.key("Y") -- 한 번 더 누르면 설치 모드로 돌아간다
				expect(controller(world).getState().Demolish).toBe(false)
				expect(controller(world).getState().Selected).toBe("Wall")
				expect(world.get(OPEN_GUI, "Mode_Rotate").Visible).toBe(true)
			end
		)

		t.test(
			"조준한 내 건설물이면 Build.Remove(id) 한 개 인자만 보내고 '철거했습니다' 를 보인다",
			function()
				local world = buildWorld()
				wallAhead(world)
				enter(world, "Wall")
				world.key("Y")
				world.step(STEP)
				expect(ghost(world)).never.toBeNil() -- 철거 표시 박스
				expect(colorIs(ghost(world), Ui.BuildMenu.DemolishColor)).toBe(true)
				world.key("C")
				local calls = world.requestsTo(REMOVE)
				expect(#calls).toBe(1)
				expect(calls[1].args.n).toBe(1)
				expect(calls[1].args[1]).toBe("B7")
				expect(#world.requestsTo(PLACE)).toBe(0)
				expect(modeText(world).Text).toBe(TEXT.OkRemoved)
				noProblems(world)
			end
		)

		t.test("철거 버튼(막대 설치 자리)도 같다. 서버 거절은 그 코드의 문구", function()
			local world = buildWorld()
			wallAhead(world)
			enter(world, "Wall")
			world.click(world.get(OPEN_GUI, "Mode_Demolish"))
			world.setBuildRemoveResult(false, "NotOwner")
			world.click(world.get(OPEN_GUI, "Mode_Place"))
			expect(#world.requestsTo(REMOVE)).toBe(1)
			expect(modeText(world).Text).toBe(TEXT.Results.NotOwner)
		end)

		t.test(
			"남의 건설물·건설물이 아닌 곳을 조준하면 서버에 보내지 않고 문구만 보인다",
			function()
				local world = buildWorld()
				wallAhead(world, { owner = 99 })
				enter(world, "Wall")
				world.key("Y")
				world.key("C")
				expect(#world.requestsTo(REMOVE)).toBe(0)
				expect(modeText(world).Text).toBe(TEXT.Results.NotOwner)
				expect(ghost(world)).toBeNil() -- 남의 것에는 철거 표시도 없다
				world.step(CLIENT.ResultClearSeconds + 0.2)
				world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(30, 0, -5)) -- 지면 쪽
				world.key("C")
				expect(#world.requestsTo(REMOVE)).toBe(0)
				expect(modeText(world).Text).toBe(TEXT.Results.NotFound)
			end
		)

		t.test(
			"건설 모드 밖(메뉴만 연 상태)에서도 Y 로 철거 모드에 들어갈 수 있고, 한 번 더 누르면 모드가 끝난다",
			function()
				local world = buildWorld()
				world.key("Y")
				expect(controller(world).getState().Demolish).toBe(true)
				world.key("Y")
				expect(controller(world).getState().Demolish).toBe(false)
				expect(controller(world).getState().Selected).toBeNil()
				expect(world.heartbeatCount()).toBe(0)
			end
		)
	end)
end
