--!nonstrict
-- 10b단계 bm-client 변이 시험(계약 §9): BuildController·CamoController·FarmController(개조 탭·토스트 앵커)의 핵심 줄을 일부러 망가뜨린 사본이 "잡히는지" 확인한다.
--   BuildController: 경보 형식 검증·토스트 상한·만료·Heartbeat 상시 연결·소리 ID 비었을 때 소리 없음·설치 인자(y 등 추가)·빨간 고스트 차단·응답 대기 중 중복 방지·철거 소유자 확인·F 키 입력 거름·
--     민간인 확인·진영 변경 시 닫기·스냅샷 Seq·형식 검증·주기 조회·요청 뒤 재조회·nil 응답 → Error·회전·건설 모드 중 F
--   CamoController: 거치대 제외·Mod_Camo 필요·복원·색 보간·같은 값 무시·차량 사라질 때 복원·Heartbeat 끊기·색 형식 검증
--   FarmController(10b): 설치 가능 확인·중복 방지·개조 탭 확인·무기 선택(보유만)·option 전달·주기 조회·Seq·대상 Instance 검증·닫으면 차고 탭·설치 뒤 재조회·토스트 앵커(건설 열기 버튼)·경보 줄 피하기
-- 방식: 컨트롤러 소스를 문자열로 읽어 한 줄을 바꾸고(tests/support/Mutate.source) ClientWorld.runSource 로 같은 가짜 세계에서 실행한다(farm_client_mutation.spec 과 같은 도우미).
--   (runSource 의 script 는 형제 모듈을 찾지 못하므로 View require 줄만 모듈 경로 표로 바꿔 끼운다. 변이와 무관한 시험 장치.)
-- 검사(check)는 변이한 컨트롤러가 든 세계를 만드는 함수를 받아 사양 규칙 하나를 확인한다. 원본은 모든 검사를 통과하고, 변이체는 자기 검사에서 실패해야 한다(검사가 오류를 던져도 실패로 센다).
local fs = require("@lune/fs")
local ClientWorld = require("../../support/ClientWorld")
local MapWorld = require("../../support/MapWorld")
local Mutate = require("../../support/Mutate")

return function(t)
	local Vector3, Color3 = MapWorld.Vector3, MapWorld.Color3
	local expect = t.expect
	local Names = t.load("shared/Names")
	local Build = t.load("shared/Config/Build")
	local Mod = t.load("shared/Config/Mod")
	local Ui = t.load("shared/Config/Ui")
	local Strings = t.load("shared/Config/Strings")
	local VehicleUiState = t.load("shared/Logic/VehicleUiState")
	local BuildUiState = t.load("shared/Logic/BuildUiState")

	local FILES = {
		BuildController = {
			"src/client/Controllers/BuildController.luau",
			{ "BuildGhostView", "BuildMenuView", "BuildToastView" },
		},
		CamoController = { "src/client/Controllers/CamoController.luau", {} },
		FarmController = { "src/client/Controllers/FarmController.luau", { "FarmToastView", "FarmGarageView" } },
	}
	local PRIORITY = { "FarmController", "BuildController", "CamoController" }
	local MENU, OPEN, GARAGE, GARAGE_OPEN = "BuildMenu", "BuildMenuOpen", "FarmGarage", "FarmGarageOpen"
	local TEXT, MODTEXT = Strings.Build, Strings.Mod
	local POLL = Build.Client.SnapshotPollSeconds
	local MOD_POLL = Mod.Client.SnapshotPollSeconds
	local TWEEN = Mod.Camo.TweenSeconds
	local TOAST_SECONDS, MAX_VISIBLE = Build.Client.ToastSeconds, Build.Client.MaxVisible
	local PLACE, REMOVE = Names.Remote.BuildPlace, Names.Remote.BuildRemove
	local INSTALL = Names.Remote.ModInstall
	local HEALTH, MOUNT, CAMO = Names.Item.Mod_Health, Names.Item.Mod_WeaponMount, Names.Item.Mod_Camo
	local SMG, PISTOL = Names.Item.Wpn_Smg_T1, Names.Item.Wpn_Pistol_T1
	local CAR = "Civ_Vehicle_1"
	local WALL = Build.Structures.Wall

	-- 컨트롤러 소스(변이 적용). 같은 가짜 세계에서 실행하려고 View require 줄을 모듈 경로 표로 바꾼다.
	local function loadSource(world, name, finds)
		local file, views = FILES[name][1], FILES[name][2]
		local source = fs.readFile(file)
		for _, pair in finds do
			source = Mutate.source(source, pair[1], pair[2])
		end
		for _, view in views do
			source = Mutate.source(
				source,
				'script.Parent.Parent:WaitForChild("Ui"):WaitForChild("' .. view .. '")',
				'{ __path = "Client/Ui/' .. view .. '" }'
			)
		end
		return world.runSource(source)
	end

	-- 변이(mutations = { 컨트롤러 이름 = { { 찾을 문자열, 바꿀 문자열 }... } })를 넣은 세계. 변이가 없는 컨트롤러는 원본 파일 그대로. 부팅 순서는 부트스트랩과 같다(Init 그 자리, Start 별도 스레드).
	local function build(mutations, o)
		o = o or {}
		local world = ClientWorld.new({
			controllers = {},
			build = true,
			mod = true,
			screen = { 1280, 720 },
			config = o.config,
		})
		world.player.UserId = 7
		local controllers = {}
		for _, name in PRIORITY do
			local finds = mutations[name]
			if finds ~= nil then
				controllers[name] = loadSource(world, name, finds)
			else
				controllers[name] = world.loadClient("Controllers/" .. name)
			end
			world.controllers[name] = controllers[name]
		end
		world.init()
		for _, name in PRIORITY do
			controllers[name].Init(world.ctx)
		end
		local spawn = world.runSource("return task").spawn
		for _, name in PRIORITY do
			spawn(controllers[name].Start, world.ctx)
		end
		world.flush()
		world.addLocalHuman({ faction = o.faction or "Civilian", position = Vector3.new(0, 5, 0) })
		world.addPart(Vector3.new(0, -0.5, 0), Vector3.new(4000, 1, 4000), "Ground") -- 지면(윗면 y 0)
		return world
	end

	local function click(world, gui, path)
		world.click(world.get(gui, path))
	end

	local function enter(world, kind)
		click(world, OPEN, "OpenButton")
		click(world, MENU, "Row_" .. (kind or "Wall") .. ".Select")
	end

	local function buildState(world)
		return world.controllers.BuildController.getState()
	end

	local function shownToasts(world)
		local count = 0
		for _, frame in world.gui("BuildToast"):FindFirstChild("Hud"):GetChildren() do
			if frame.Visible ~= false then
				count += 1
			end
		end
		return count
	end

	local function alarm(world, o)
		pcall(world.fireBuildAlarm, world.buildAlarmPayload(o))
	end

	local function sounds(world)
		local count = 0
		for _, child in world.playerGui:GetChildren() do
			if child.ClassName == "Sound" then
				count += 1
			end
		end
		return count
	end

	local function car(world)
		return world.addModVehicleModel(CAR, { position = Vector3.new(0, 3, 0), owner = 7 })
	end

	local function openMods(world)
		click(world, GARAGE_OPEN, "OpenButton")
		click(world, GARAGE, "TabMods")
	end

	local function withTarget(world, o)
		local model = car(world)
		o = o or {}
		o.Target, o.TargetVehicleId = model, CAR
		world.setModSnapshot(world.modSnapshot(o))
		return model
	end

	local function rgb(part)
		return { part.Color.R * 255, part.Color.G * 255, part.Color.B * 255 }
	end

	-- 칠할 수 있는 차량(원래 색·재질을 준 Body, 거치대 하위 Model)
	local function paintableCar(world)
		local model = car(world)
		local body = model:FindFirstChild("Body")
		body.Color = Color3.fromRGB(200, 50, 50)
		body.Material = "Material.Metal"
		local mount = world.newInstance("Model")
		mount:SetAttribute("AssetId", "Mod_MountVisual")
		local mountBody = world.newInstance("Part")
		mountBody.Name = "MountBody"
		mountBody.Color = Color3.fromRGB(99, 99, 99)
		mountBody.Material = "Material.Plastic"
		mountBody.Parent = mount
		mount.Parent = model
		world.flush()
		return model, body, mountBody
	end

	local function paint(world, model, color, material)
		world.setVehicleMods(model, { CAMO })
		world.setCamo(model, Color3.fromRGB(color[1], color[2], color[3]), material or "Grass")
	end

	-- 검사: 이름 → function(make(mutations?)) → boolean. make 가 변이를 받는다(원본 검사는 make 에 빈 표).
	local CHECKS = {
		alarmFormat = function(make)
			local world = make()
			for _, payload in { { Kind = "Nope" }, { Kind = "Wall" }, { X = 0 / 0 }, { DeviceId = "" } } do
				alarm(world, payload)
			end
			pcall(world.fireBuildAlarm, "문자열")
			return buildState(world).ToastCount == 0 and world.heartbeatCount() == 0
		end,
		toastCap = function(make)
			local world = make()
			for index = 1, MAX_VISIBLE + 2 do
				alarm(world, { DeviceId = "B" .. index, Kind = "Tripwire", X = 10, Z = 0 })
			end
			return buildState(world).ToastCount == MAX_VISIBLE and shownToasts(world) == MAX_VISIBLE
		end,
		toastExpiry = function(make)
			local world = make()
			alarm(world, { Kind = "Tripwire", X = 10, Z = 0 })
			world.step(TOAST_SECONDS + 1)
			return buildState(world).ToastCount == 0 and shownToasts(world) == 0
		end,
		heartbeatOnDemand = function(make)
			local world = make()
			local idle = world.heartbeatCount()
			alarm(world, { Kind = "Tripwire", X = 10, Z = 0 })
			local active = world.heartbeatCount()
			world.step(TOAST_SECONDS + 1)
			return idle == 0 and active == 1 and world.heartbeatCount() == 0
		end,
		noSoundWhenEmpty = function(make)
			local world = make(nil, {
				config = function(config)
					config.Build.Alarm.Sounds.PressurePlate.SoundId = ""
				end,
			})
			alarm(world, { Kind = "PressurePlate", X = 10, Z = 0 })
			return sounds(world) == 0 and buildState(world).ToastCount == 1
		end,
		placeArgs = function(make)
			local world = make()
			enter(world)
			world.key("C")
			local calls = world.requestsTo(PLACE)
			return #calls == 1 and calls[1].args.n == 4 and calls[1].args[1] == "Wall" and calls[1].args[4] == 0
		end,
		redGhostBlocked = function(make)
			local world = make()
			world.workspace:FindFirstChild("Ground"):Destroy() -- 지면 없음
			world.flush()
			enter(world)
			world.key("C")
			return #world.requestsTo(PLACE) == 0
		end,
		busyGuard = function(make)
			local world = make()
			enter(world)
			world.server[PLACE] = function()
				return coroutine.yield(ClientWorld.PENDING)
			end
			world.key("C")
			world.key("C")
			return #world.requestsTo(PLACE) == 1
		end,
		removeOwner = function(make)
			local world = make()
			world.addBuildModel({ id = "B7", owner = 99, position = Vector3.new(0, WALL.PivotHeight, -10) })
			world.lookCamera(Vector3.new(0, 10, 0), Vector3.new(0, WALL.PivotHeight, -10))
			enter(world)
			world.key("Y")
			world.key("C")
			return #world.requestsTo(REMOVE) == 0
		end,
		keyFilter = function(make)
			local world = make()
			world.key("F", true) -- 처리된 입력
			local processed = world.get(MENU, "Backdrop").Visible
			world.input.focusTextBox(world.newInstance("TextBox"))
			world.key("F") -- 글자 입력 중
			return processed == false and world.get(MENU, "Backdrop").Visible == false
		end,
		civilianOnly = function(make)
			local world = make(nil, { faction = "Military" })
			world.key("F")
			return world.get(MENU, "Backdrop").Visible == false and #world.requestsTo(Names.Remote.BuildGetState) == 0
		end,
		factionClose = function(make)
			local world = make()
			click(world, OPEN, "OpenButton")
			world.setFaction("Military")
			return world.get(MENU, "Backdrop").Visible == false and world.heartbeatCount() == 0
		end,
		snapshotSeq = function(make)
			local world = make()
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 10, Counts = { Wall = 2 } }))
			click(world, OPEN, "OpenButton")
			world.setBuildSnapshot(world.buildSnapshot({ Seq = 9, Counts = { Wall = 7 } }))
			world.step(POLL + 0.2)
			return world.get(MENU, "Row_Wall.Select").Text
				== string.format(TEXT.Count, 2, Build.Limits.PerPlayerKind.Wall)
		end,
		snapshotFormat = function(make)
			local world = make()
			click(world, OPEN, "OpenButton")
			world.setBuildSnapshot({ Seq = 50, CooldownEndsAt = 0, Counts = { Wall = -1 } })
			world.step(POLL + 0.2)
			return world.get(MENU, "Row_Wall.Select").Text
				== string.format(TEXT.Count, 0, Build.Limits.PerPlayerKind.Wall)
		end,
		poll = function(make)
			local world = make()
			click(world, OPEN, "OpenButton")
			world.step(POLL + 0.3)
			return #world.requestsTo(Names.Remote.BuildGetState) == 2
		end,
		refetch = function(make)
			local world = make()
			enter(world)
			local before = #world.requestsTo(Names.Remote.BuildGetState)
			world.key("C")
			return #world.requestsTo(Names.Remote.BuildGetState) == before + 1
		end,
		nilResponse = function(make)
			local world = make()
			enter(world)
			world.server[PLACE] = function()
				return nil
			end
			world.key("C")
			return world.get(OPEN, "ModeText").Text == TEXT.Results.Error
		end,
		rotate = function(make)
			local world = make()
			enter(world)
			world.key("T")
			return buildState(world).Yaw == Build.Place.YawStep
		end,
		fExitsMode = function(make)
			local world = make()
			enter(world)
			world.key("F")
			return buildState(world).Selected == nil and world.get(MENU, "Backdrop").Visible == false
		end,
		camoMount = function(make)
			local world = make()
			local model, _, mountBody = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN * 2)
			return mountBody.Material == "Material.Plastic" and rgb(mountBody)[1] == 99
		end,
		camoNeedsMod = function(make)
			local world = make()
			local model, body = paintableCar(world)
			world.setCamo(model, Color3.fromRGB(10, 120, 10), "Grass") -- Mod_Camo 가 없다
			world.step(TWEEN * 2)
			return body.Material == "Material.Metal"
		end,
		camoRestore = function(make)
			local world = make()
			local model, body = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN * 2)
			world.setCamo(model, nil, nil)
			return body.Material == "Material.Metal" and math.abs(rgb(body)[1] - 200) < 1e-6
		end,
		camoTween = function(make)
			local world = make()
			local model, body = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN / 2)
			local half = rgb(body)[1]
			return half < 200 and half > 10
		end,
		camoSameValue = function(make)
			local world = make()
			local model = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN * 2)
			world.setVehicleMods(model, { HEALTH, CAMO }) -- 다른 속성만 바뀌어 다시 읽어도 같은 목표다
			return world.heartbeatCount() == 0
		end,
		camoUnbind = function(make)
			local world = make()
			local model, body = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN * 2)
			world.CollectionService:RemoveTag(model, Names.Tag.Vehicle)
			world.flush()
			return math.abs(rgb(body)[1] - 200) < 1e-6
		end,
		camoHeartbeat = function(make)
			local world = make()
			local model = paintableCar(world)
			paint(world, model, { 10, 120, 10 })
			world.step(TWEEN * 2)
			return world.heartbeatCount() == 0
		end,
		camoColorType = function(make)
			local world = make()
			local model, body = paintableCar(world)
			world.setVehicleMods(model, { CAMO })
			model:SetAttribute(Names.Attr.CamoColor, "초록")
			model:SetAttribute(Names.Attr.CamoMaterial, "Grass")
			world.flush()
			world.step(TWEEN * 2)
			return body.Material == "Material.Metal" and world.errors[1] == nil
		end,
		installGuard = function(make)
			local world = make()
			withTarget(world) -- 부품 없음
			openMods(world)
			world.controllers.FarmController.getGarageView().InstallPressed:Fire(HEALTH) -- View 의 비활성 확인을 거치지 않은 신호
			world.flush()
			return #world.requestsTo(INSTALL) == 0
		end,
		installBusy = function(make)
			local world = make()
			world.setFarmUnlocked({ [HEALTH] = true })
			withTarget(world)
			openMods(world)
			world.server[INSTALL] = function()
				return coroutine.yield(ClientWorld.PENDING)
			end
			click(world, GARAGE, "ModRow_" .. HEALTH .. ".Install")
			click(world, GARAGE, "ModRow_" .. HEALTH .. ".Install")
			return #world.requestsTo(INSTALL) == 1
		end,
		optionOwned = function(make)
			local world = make()
			world.setFarmUnlocked({ [MOUNT] = true })
			withTarget(world, { OwnedWeapons = { [SMG] = true } })
			openMods(world)
			local unowned = world.get(GARAGE, "Option_" .. PISTOL)
			local before = unowned.BackgroundColor3
			world.controllers.FarmController.getGarageView().OptionPressed:Fire(PISTOL) -- View 의 보유 확인을 거치지 않은 신호
			world.flush()
			return unowned.BackgroundColor3 == before -- 고르지 못했으니 '선택됨' 색이 아니다
		end,
		optionSent = function(make)
			local world = make()
			world.setFarmUnlocked({ [MOUNT] = true })
			withTarget(world, { OwnedWeapons = { [SMG] = true } })
			openMods(world)
			click(world, GARAGE, "Option_" .. SMG)
			click(world, GARAGE, "ModRow_" .. MOUNT .. ".Install")
			local calls = world.requestsTo(INSTALL)
			return #calls == 1 and calls[1].args[3] == SMG
		end,
		modPoll = function(make)
			local world = make()
			withTarget(world)
			openMods(world)
			world.step(MOD_POLL + 0.3)
			return #world.requestsTo(Names.Remote.ModGetState) == 2
		end,
		modSeq = function(make)
			local world = make()
			local model = withTarget(world, { Seq = 10 })
			openMods(world)
			world.setModSnapshot(world.modSnapshot({ Seq = 9 })) -- 낡은 번호(대상 없음)
			world.step(MOD_POLL + 0.2)
			return world.get(GARAGE, "ModTarget").Text == string.format(MODTEXT.Target, Strings.Items[CAR].Name)
				and model ~= nil
		end,
		modTargetInstance = function(make)
			local world = make()
			withTarget(world, { Seq = 10 })
			openMods(world)
			world.setModSnapshot({
				Seq = 20,
				CooldownEndsAt = 0,
				Installed = {},
				OwnedWeapons = {},
				Target = "모델 아님",
				TargetVehicleId = Names.Item.Civ_Vehicle_2,
			})
			world.step(MOD_POLL + 0.2)
			return world.get(GARAGE, "ModTarget").Text == string.format(MODTEXT.Target, Strings.Items[CAR].Name)
		end,
		closeResetsTab = function(make)
			local world = make()
			withTarget(world)
			openMods(world)
			click(world, GARAGE, "Close")
			click(world, GARAGE_OPEN, "OpenButton")
			return world.controllers.FarmController.getState().Tab == "Garage"
		end,
		installRefetch = function(make)
			local world = make()
			world.setFarmUnlocked({ [HEALTH] = true })
			withTarget(world)
			openMods(world)
			local before = #world.requestsTo(Names.Remote.ModGetState)
			click(world, GARAGE, "ModRow_" .. HEALTH .. ".Install")
			return #world.requestsTo(Names.Remote.ModGetState) == before + 1
		end,
		farmAnchor = function(make)
			local world = make()
			world.fireFarmResult(world.farmResultPayload({ Kind = "Empty" }))
			local garage = VehicleUiState.openButtonRect(Ui, { w = 1280, h = 720 })
			local anchor = BuildUiState.openButtonRect(Ui.BuildMenu, garage)
			local row = world.gui("FarmToast"):FindFirstChild("Hud"):FindFirstChild("Row1")
			return math.abs(row.Position.YOffset - (anchor.y + anchor.h + Ui.FarmToast.AnchorGap)) < 1e-6
		end,
		farmAvoidsAlarm = function(make)
			local world = make()
			-- 경보 줄이 기본 자리를 차지한 뒤 파밍 토스트가 그 줄과 겹치지 않는다(좁은 화면이면 빈자리로 옮겨 간다)
			world.setViewport(360, 640)
			world.flush()
			alarm(world, { Kind = "Tripwire", X = 10, Z = 0 })
			world.fireFarmResult(world.farmResultPayload({ Kind = "Empty" }))
			world.step(0.2)
			local rects = world.controllers.BuildController.getToastRects()
			local row = world.gui("FarmToast"):FindFirstChild("Hud"):FindFirstChild("Row1")
			if row == nil or row.Visible == false or #rects == 0 then
				return false
			end
			local farm =
				{ x = row.Position.XOffset, y = row.Position.YOffset, w = row.Size.XOffset, h = row.Size.YOffset }
			local a = rects[1]
			local width = math.min(a.x + a.w, farm.x + farm.w) - math.max(a.x, farm.x)
			local height = math.min(a.y + a.h, farm.y + farm.h) - math.max(a.y, farm.y)
			return width <= 0 or height <= 0
		end,
	}

	-- 변이: { 설명, 컨트롤러, 찾을 문자열, 바꿀 문자열, 잡아야 하는 검사 }
	-- stylua: ignore start
	local MUTANTS = {
		{ "경보 형식 검증 삭제", "BuildController", "local alarm = BuildUiState.parseAlarm(s.clientCfg, BuildKinds, raw)", "local alarm = BuildUiState.parseAlarm(s.clientCfg, BuildKinds, raw) or { DeviceId = \"X\", Kind = \"Tripwire\", X = 0, Z = 0, ServerTime = 0 }", "alarmFormat" },
		{ "토스트 상한 삭제", "BuildController", "while #s.toasts > s.maxVisible do", "while #s.toasts > 99 do", "toastCap" },
		{ "토스트 만료 삭제", "BuildController", "if now - toast.At < s.toastSeconds then", "if true then", "toastExpiry" },
		{ "Heartbeat 상시 연결", "BuildController", "if s.destroyed or not (engaged(s) or #s.toasts > 0) then", "if s.destroyed then", "heartbeatOnDemand" },
		{ "소리 ID 빈 문자열 확인 삭제", "BuildController", "not Validate.string(entry.SoundId, nil, 1)", "false", "noSoundWhenEmpty" },
		{ "설치 인자에 y 추가", "BuildController", "send(s, false, Names.Remote.BuildPlace, ghost.Kind, ghost.X, ghost.Z, ghost.Yaw)", "send(s, false, Names.Remote.BuildPlace, ghost.Kind, ghost.X, ghost.Z, ghost.Yaw, 5)", "placeArgs" },
		{ "빨간 고스트 차단 삭제", "BuildController", "if not ghost.Valid then", "if false then", "redGhostBlocked" },
		{ "응답 대기 중 중복 방지 삭제", "BuildController", "if s.destroyed or s.busy or not inMode(s) or not canUseBuild(s) then", "if s.destroyed or not inMode(s) or not canUseBuild(s) then", "busyGuard" },
		{ "철거 소유자 확인 삭제", "BuildController", "if owner ~= s.player.UserId then", "if false then", "removeOwner" },
		{ "F 키 입력 거름 삭제", "BuildController", "if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then", "if s.destroyed then", "keyFilter" },
		{ "열기 전 민간인 확인 삭제", "BuildController", "\tif not canUseBuild(s) then\n\t\treturn -- 민간인이 아니거나 죽었다", "\tif false then\n\t\treturn -- 민간인이 아니거나 죽었다", "civilianOnly" },
		{ "진영 변경 시 닫기 삭제", "BuildController", "if not viewModel.ButtonVisible and (engaged(s) or s.snapshot ~= nil) then", "if false then", "factionClose" },
		{ "스냅샷 Seq 검사 삭제", "BuildController", "or not BuildUiState.acceptSnapshot(s.lastSeq, snapshot.Seq)", "", "snapshotSeq" },
		{ "스냅샷 형식 검증 삭제", "BuildController", "local snapshot = BuildUiState.parseSnapshot(s.clientCfg, BuildKinds, raw)", "local snapshot = raw", "snapshotFormat" },
		{ "주기 조회 삭제", "BuildController", "if s.pollAccumulator >= s.pollSeconds and not s.fetching then", "if false then", "poll" },
		{ "요청 뒤 재조회 삭제", "BuildController", "\tif engaged(s) then\n\t\tfetchSnapshot(s) -- 개수·쿨다운을 곧바로 다시 보여 준다", "\tif false then\n\t\tfetchSnapshot(s) -- 개수·쿨다운을 곧바로 다시 보여 준다", "refetch" },
		{ "nil 응답을 성공으로 처리", "BuildController", "local ok = called and accepted == true", "local ok = called", "nilResponse" },
		{ "회전 삭제", "BuildController", "s.yaw = BuildUiState.rotateYaw(s.buildCfg, s.yaw)", "s.yaw = s.yaw", "rotate" },
		{ "건설 모드 중 F 로 끝내기 삭제", "BuildController", "\t\tif inMode(s) then\n\t\t\texitAll(s)", "\t\tif false then\n\t\t\texitAll(s)", "fExitsMode" },
		{ "거치대 제외 삭제", "CamoController", "\t\t\tand not isMountPart(entry.Model, descendant)\n", "", "camoMount" },
		{ "Mod_Camo 확인 삭제", "CamoController", "if mods[Names.Item.Mod_Camo] ~= true then", "if false then", "camoNeedsMod" },
		{ "속성이 지워져도 복원 안 함", "CamoController", "\tif target == nil or materialName == nil then\n\t\trestore(s, entry)\n\t\treturn", "\tif target == nil or materialName == nil then\n\t\treturn", "camoRestore" },
		{ "색 보간 삭제(바로 바뀜)", "CamoController", "\t\tsetTweening(s, entry, true)", "\t\tfor part in entry.Starts do\n\t\t\tpart.Color = fromColor(target)\n\t\tend", "camoTween" },
		{ "같은 값도 다시 칠함", "CamoController", "and entry.Material == materialName", "and false", "camoSameValue" },
		{ "차량이 사라질 때 복원 삭제", "CamoController", "\trestore(s, entry)\n\tentry.Janitor:Cleanup()", "\tentry.Janitor:Cleanup()", "camoUnbind" },
		{ "Heartbeat 안 끊음", "CamoController", "if s.destroyed or s.tweeningCount <= 0 then", "if s.destroyed then", "camoHeartbeat" },
		{ "색 속성 형식 검증 삭제", "CamoController", "typeof(colorValue) ~= \"Color3\" or ", "", "camoColorType" },
		{ "누를 수 없는 줄 확인 삭제", "FarmController", "if row == nil or not row.CanInstall then", "if row == nil then", "installGuard" },
		{ "설치 중복 방지 삭제", "FarmController", "if s.destroyed or s.modBusy or not s.open or s.tab ~= \"Mods\" or type(modId) ~= \"string\" then", "if s.destroyed or not s.open or s.tab ~= \"Mods\" or type(modId) ~= \"string\" then", "installBusy" },
		{ "무기 보유 확인 삭제", "FarmController", "if option.Owned then", "if true then", "optionOwned" },
		{ "무기 option 전달 삭제", "FarmController", "local option: string? = if row.NeedsOption then s.selectedOption else nil", "local option: string? = nil", "optionSent" },
		{ "개조 주기 조회 삭제", "FarmController", "if s.modPollAccumulator >= s.modClient.SnapshotPollSeconds and not s.modFetching then", "if false then", "modPoll" },
		{ "개조 스냅샷 Seq 검사 삭제", "FarmController", "or not ModUiState.acceptSnapshot(s.modLastSeq, snapshot.Seq)", "", "modSeq" },
		{ "개조 대상 Instance 검증 삭제", "FarmController", "return typeof(value) == \"Instance\" and (value :: Instance):IsA(\"Model\")", "return true", "modTargetInstance" },
		{ "창을 닫아도 개조 탭 유지", "FarmController", "\ts.tab = \"Garage\"\n\ts.modSnapshot = nil", "\ts.modSnapshot = nil", "closeResetsTab" },
		{ "설치 뒤 개조 재조회 삭제", "FarmController", "fetchModSnapshot(s) -- 설치된 개조·쿨다운을 곧바로 다시 보여 준다", "", "installRefetch" },
		{ "토스트 앵커를 차고 열기 버튼으로", "FarmController", "local anchor = BuildUiState.openButtonRect(s.config.Ui.BuildMenu, garageRect)", "local anchor = garageRect", "farmAnchor" },
		{ "경보 줄 피하기 삭제", "FarmController", "for _, rect in build.getToastRects() do", "for _, rect in {} do", "farmAvoidsAlarm" },
	}
	-- stylua: ignore end

	local function runCheck(name, mutations, options)
		local ok, result = pcall(CHECKS[name], function(muts, opts)
			return build(muts or mutations or {}, opts or options)
		end)
		return ok and result == true
	end

	t.test("원본 컨트롤러는 모든 변이 검사를 통과한다", function()
		local failed = {}
		for name in CHECKS do
			if not runCheck(name, {}) then
				table.insert(failed, name)
			end
		end
		table.sort(failed)
		expect(failed).toEqual({})
	end)

	t.test("검사 이름이 모두 변이에 쓰인다(안 쓰이는 검사 없음)", function()
		local used = {}
		for _, mutant in MUTANTS do
			used[mutant[5]] = true
			expect(CHECKS[mutant[5]]).never.toBeNil()
		end
		local unused = {}
		for name in CHECKS do
			if not used[name] then
				table.insert(unused, name)
			end
		end
		table.sort(unused)
		-- 원본 검사만 두는 이름은 허용하지 않는다(규칙 하나에 변이 하나 이상)
		expect(unused).toEqual({})
	end)

	for _, mutant in MUTANTS do
		t.test("변이: " .. mutant[1] .. " → " .. mutant[5] .. " 검사가 잡는다", function()
			local mutations = { [mutant[2]] = { { mutant[3], mutant[4] } } }
			expect(runCheck(mutant[5], mutations)).toBe(false)
		end)
	end
end
