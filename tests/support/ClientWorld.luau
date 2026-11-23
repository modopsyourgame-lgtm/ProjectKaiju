--!nonstrict
-- 클라이언트 컨트롤러·View 시험용 가짜 Roblox 세계(Lune 전용). 스펙이 아니라 도우미 모듈이라 tests/unit 밖에 둔다.
-- tests/unit/faction/client_ui_sim.spec.luau 의 가짜 GUI 세계를 복사·일반화한 것이다(원본 스펙은 그대로 둔다).
--
-- Roblox 의 필요한 일부(Instance 와 GUI 속성·이벤트, Enum, UDim2/Color3/Vector2, UserInputService, RunService.Heartbeat, task,
-- Players.LocalPlayer, Net)를 가짜로 만들고, 진짜 컨트롤러·View·공용 모듈의 소스를 luau.load 로 읽어 같은 가짜 환경에서 실행한다.
-- 시간은 가짜 시계(world.step)로 흘리므로 결정적이다. 실제 렌더링(글자 모양·겹침·색)·실제 터치·복제 타이밍은 흉내 내지 못한다.
--
-- 사용(프로젝트 루트에서 실행. 스펙 파일 기준 상대 경로):
--     local ClientWorld = require("../../support/ClientWorld")
--     local world = ClientWorld.new({
--         controllers = { "DataController", "ShopController" },      -- src/client/Controllers/<이름>.luau (부트스트랩처럼 Priority 순으로 Init/Start)
--         screen = { 1280, 720 }, touchOnly = false, noPlayerGui = false,
--         config = function(config) end,                              -- 섹션 표(Config.Ui 등)를 고쳐서 경계값을 시험한다(얼리지 않은 새 사본)
--         overrides = function(world) return { ["UnlockCatalog"] = ... } end, -- 공용 모듈 대신 쓸 값(이름 = src/shared 아래 경로, 확장자 없이)
--     })
--     world.server["Shop.Purchase"] = function(itemId) return true, "Ok" end -- 서버 흉내(Net.invokeServer 의 응답)
--     world.boot(); world.click(world.get("Shop", "Backdrop.Panel.Close"))
--
-- 모듈은 처음 require 될 때 읽는다: "RS/Shared/<경로>" = src/shared/<경로>.luau, "Client/<경로>" = src/client/<경로>.luau.
--
-- ■ 3b단계 확장(전부 추가. 계약: docs/stages/stage-3b.md §12 test-support)
--   world.workspace = 가짜 Workspace Instance(Attribute·GetAttributeChangedSignal·GetServerTimeNow). 서버가 바꾼 것처럼: world.setWorkspaceAttr(이름, 값)
--     (같은 프레임의 task.defer 갱신까지 처리). game:GetService("Workspace") 도 같은 것.
--   task.delay 가 스레드를 돌려주고 task.cancel(스레드) 가 있다(대기 중인 delay·wait 를 취소). world.pendingTimers() = 아직 깨어나지 않은 delay·wait 스레드 수
--     (Heartbeat 연결 없이 task.delay 한 번만 쓰는지 볼 때), world.heartbeatCount() 는 기존대로 Heartbeat 연결 수.
--   world.runSource(소스) = 소스 문자열을 같은 가짜 환경에서 실행(전역 workspace·task 시험용).
--   Vector3·CFrame·Region3·Vector3int16·typeof 가짜(tests/support/MapWorld.luau). Color3·UDim2·Enum 은 이 파일의 기존 가짜를 그대로 쓴다.
--
-- ■ 4단계 확장(전부 추가. 계약: docs/stages/stage-4.md §9.1·§12. 규칙·사용법의 자세한 설명은 tests/support/CombatWorld.luau 머리말)
--   입력: UserInputService.InputBegan/InputEnded/InputChanged·GetFocusedTextBox·GetMouseLocation·IsKeyDown·IsMouseButtonPressed.
--     world.input.press(이름, gameProcessed?)/release/tap/scroll(delta)/moveMouse/focusTextBox(칸). 이름 = "R"·"One"·"LeftShift"(KeyCode) 또는 "MouseButton1"·"Touch"(UserInputType).
--   카메라: workspace.CurrentCamera = world.camera(CFrame·FieldOfView·ViewportSize·ViewportPointToRay). world.lookCamera(위치, 목표)·world.setViewport(w, h).
--   Raycast: workspace:Raycast + RaycastParams.new() + Enum.RaycastFilterType(문자열 열거형). world.addTarget(part)·world.addPart(위치, 크기, 이름)·
--     world.setRaycastHandler(fn)·world.raycastCalls(호출 기록). 내 캐릭터: world.addLocalCharacter({ position, rig }). 살아 있음: world.setAlive(true|false).
--   RunService.RenderStepped·BindToRenderStep/UnbindFromRenderStep(world.step 이 Heartbeat 앞에서 부른다). world.renderSteppedCount()·world.renderBindCount().
--   Net.fireServer 기록: world.firedServer("Combat.Fire") = { { name, args(table.pack), time }, ... }, world.serverEvents[이름] = 서버 흉내(선택).
--   Vector2 에 + - * / 와 Magnitude 가 생겼다(기존 비교·필드는 그대로). Instance: BasePart 계열 IsA·Position(CFrame 에서)·IsDescendantOf·FindFirstChild(이름, 재귀).
--
-- ■ 5a단계 확장(opts.monster = true 일 때만. 계약: docs/stages/stage-5a.md §9.1. 자세한 사용법은 tests/support/MonsterWorld.luau 머리말)
--   game:GetService("CollectionService")(= world.CollectionService: AddTag/GetTagged/HasTag/GetInstanceAddedSignal/GetInstanceRemovedSignal)와 Instance:AddTag/RemoveTag/HasTag/GetTags,
--     Model:GetBoundingBox/GetExtentsSize. Player.CameraMaxZoomDistance/CameraMinZoomDistance(기본 128/0.5)와 바뀐 기록 world.zoomLog.
--   world.mouse1Down/mouse1Up/mouse1Click(gameProcessed?), world.aimCamera(방향)·world.cameraLook(). 괴수 캐릭터: world.addLocalMonster({ monsterId, position, health })(내 캐릭터),
--     world.addMonster({ name, monsterId, position })(남의 괴수), world.removeMonster(모델), world.setMonsterAttr(모델, 이름, 값).
--
-- ■ 5b단계 확장(opts.detectflight = true 일 때만. 계약: docs/stages/stage-5b.md §9.1. 자세한 사용법은 tests/support/DetectFlightWorld.luau 머리말)
--   opts.monster 를 안 주면 monster = true 를 같이 켠다(opts.monster = false 와는 함께 못 쓴다). 더해지는 것: 닫힌 가짜 Enum(HighlightDepthMode·ActuatorRelativeTo·VelocityConstraintMode·
--   ForceLimitMode·OrientationAlignmentMode), Instance.new 로 만든 Highlight·LinearVelocity·AlignOrientation·Attachment·Humanoid 의 기록(world.createdInstances/liveInstances/peakLive)과
--   속성 쓰기 기록(world.writesOf/lastWrite), Humanoid 기본값(MoveDirection·PlatformStand·AutoRotate·Died), Model:GetPivot, world.keyDown/keyUp/key, world.setMoveDirection,
--   world.setFlight/setFaction/setPhase/killHumanoid, world.addTargetModel/moveModel/streamOut/streamIn/integrateFlight, world.sendDetection(Detection.State 수신).
--
-- ■ 6a단계 확장(opts.vehicle 을 켤 때만. 계약: docs/stages/stage-6a.md §9.1. 자세한 사용법은 tests/support/VehicleWorld.luau 머리말)
--   opts.detectflight 를 안 주면 detectflight = true 를 같이 켠다(opts.detectflight = false 와는 함께 못 쓴다). 더해지는 것: Seat·VehicleSeat(BasePart 계열, Throttle/Steer 입력),
--   Humanoid.Seated·SeatPart·Sit, AngularVelocity 기록(createdInstances/liveInstances/writesOf), world.addLocalHuman/addVehicleModel/seatLocal/unseatLocal/setThrottle/setSteer/
--   setVehicleAttr/setAssemblyVelocity/integrateVehicle, Net.invokeServer 가짜 응답(world.setSnapshot/setSummonResult/vehicleSnapshot, world.server 직접 지정이 우선).

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local MapWorld = require("./MapWorld")
local CombatWorld = require("./CombatWorld")
local MonsterWorld = require("./MonsterWorld")
local DetectFlightWorld = require("./DetectFlightWorld")
local VehicleWorld = require("./VehicleWorld")
local ProjectileWorld = require("./ProjectileWorld")
local AircraftWorld = require("./AircraftWorld")
local ShipWorld = require("./ShipWorld")
local CarrierWorld = require("./CarrierWorld")
local BaseWorld = require("./BaseWorld")
local DestructionWorld = require("./DestructionWorld")
local FarmWorld = require("./FarmWorld")
local BuildWorld = require("./BuildWorld")
local ModWorld = require("./ModWorld")
local RadioWorld = require("./RadioWorld")

local ClientWorld = {}

local SERVER_TIME_BASE = 5000 -- workspace:GetServerTimeNow() 의 기준점(가짜 시계 0 일 때의 값)
local DEFAULT_TICK = 0.1 -- world.step 의 걸음(초)
local DEFAULT_PRIORITY = 100 -- 컨트롤러에 Priority 가 없을 때(부트스트랩 규칙)
local DEFAULT_SCREEN = { 1280, 720 }
local TIME_EPSILON = 1e-9
local SHARED_PREFIX = "RS/Shared/"
local CLIENT_PREFIX = "Client/"
local CONFIG_DIR = "src/shared/Config"

-- 서버 응답을 기다리는 중임을 나타내는 yield 표식(world.server 핸들러가 coroutine.yield(ClientWorld.PENDING) 하면 world.respond 가 깨운다)
local PENDING = {}
ClientWorld.PENDING = PENDING

local function joinArgs(...)
	local parts = {}
	for index = 1, select("#", ...) do
		table.insert(parts, tostring((select(index, ...))))
	end
	return table.concat(parts, " ")
end

-- ■ 6b단계 확장(opts.projectile = true 일 때만. 계약: docs/stages/stage-6b.md §9.1. 자세한 사용법은 tests/support/ProjectileWorld.luau 머리말)
--   opts.vehicle 을 안 주면 vehicle = true 를 같이 켠다(opts.vehicle = false 와는 함께 못 쓴다). 더해지는 것: GuiObject InputBegan/InputEnded/MouseButton1Down/MouseButton1Up 이벤트와
--   world.pressButton/releaseButton/tapButton, Motor6D·WeldConstraint 기본값·기록(Motor6D 는 Part1.CFrame = Part0 × C0 × Transform × C1⁻¹ 로 Part1 을 옮긴다)·world.solveMotors/motorFrame,
--   world.aimCameraAt/screenCenterRay/addGround/stepFrames, world.addDrivenVehicle/setVehicleCFrame, Net.invokeServer 가짜 응답 Vehicle.WeaponGetState(world.weaponSnapshot/setWeaponSnapshot),
--   world.sendWeaponState/sendProjectileSpawned/sendProjectileEnded.
-- ■ 6c단계 확장(opts.aircraft = true 일 때만. 계약: docs/stages/stage-6c.md §9.1. 자세한 사용법은 tests/support/AircraftWorld.luau 머리말)
--   opts.projectile 을 안 주면 projectile = true 를 같이 켠다(opts.projectile = false 와는 함께 못 쓴다). 더해지는 것: 가짜 game:GetService("ContextActionService")(world.actionBindings/
--   actionBinding/actionBindCalls/actionUnbindCalls/pressSunk), 닫힌 Enum.ContextActionResult·ContextActionPriority, world.setGround(지면 Raycast 주입), world.addDrivenAircraft,
--   world.integrateAircraft(LinearVelocity Vector 모드·AlignOrientation 대로 모델을 옮기고 돌린다).
-- ■ 7a단계 확장(opts.ship = true 일 때만. 계약: docs/stages/stage-7a.md §9.1. 자세한 사용법은 tests/support/ShipWorld.luau 머리말)
--   opts.projectile 을 안 주면 projectile = true 를 같이 켠다(opts.projectile = false 와는 함께 못 쓴다). 더해지는 것: Net.invokeServer("Ship.GetNavMask") 가짜 응답(world.setNavMaskResponse·navMaskCalls·navMaskPacked),
--   world.setMapReady(Workspace Attr MapReady), 가짜 ContextActionService(6c 와 같은 것, 호출 0 확인용), world.addDrivenShip, world.integrateShip(LinearVelocity Vector 모드·AlignOrientation 대로 모델을 옮기고 돌린다).
-- ■ 7b단계 확장(opts.carrier = true 일 때만. 계약: docs/stages/stage-7b.md §9.1. 자세한 사용법은 tests/support/CarrierWorld.luau 머리말)
--   opts.ship 과 opts.aircraft 를 안 줬으면 같이 켠다(opts.ship = false·opts.aircraft = false·opts.projectile = false 와는 함께 못 쓴다). 더해지는 것: Net.invokeServer("Spawn.GetChoices"·"Spawn.SetChoice") 가짜 응답
--   (world.setChoicesResponse·setSetChoiceResponse·getChoicesCalls·setChoiceCalls·clearChoiceCalls·choicesSnapshot·choiceEntry), world.fireChoiceChanged(Spawn.ChoiceChanged 수신),
--   world.vehicleSnapshot 이 BasePads·Deck 을 담을 수 있다.
-- ■ 8단계 확장(opts.base = true 일 때만. 계약: docs/stages/stage-8.md §9.1. 자세한 사용법은 tests/support/BaseWorld.luau 머리말)
--   다른 부품을 따로 켜지 않는다(순수 클라이언트 토스트 시험용). 더해지는 것: world.baseStatusPayload·fireBaseStatus(Base.StatusChanged 수신)·setBaseFolder(가짜 Workspace.Map.Bases.<BaseId> Attribute)·
--   setFaction(5b 가 켜졌으면 그것 그대로)·toastRows(ScreenGui "BaseToast" 의 보이는 줄)·stepClient(초).
-- ■ 9a단계 확장(opts.destruction = true 일 때만. 계약: docs/stages/stage-9a.md §9.1. 자세한 사용법은 tests/support/DestructionWorld.luau 머리말)
--   다른 부품을 따로 켜지 않는다(순수 클라이언트 잔해 연출 시험용). 더해지는 것: world.debrisPayload(o?)(유효한 Destruction.Debris 페이로드)·world.fireDebris(payload)(수신)·
--   world.debrisParts()(Workspace.DebrisFx 의 잔해 파트 목록)·world.stepClient(초, 걸음?)(8단계가 이미 만들었으면 그것 그대로). 모바일 판정은 기존 opts.touchOnly. CFrame.fromAxisAngle 가짜가 있다(MapWorld).
-- ■ 10a단계 확장(opts.farm = true | { dataController = false, noProfile = true } 일 때만. 계약: docs/stages/stage-10a.md §9. 자세한 사용법은 tests/support/FarmWorld.luau 머리말)
--   opts.vehicle 을 안 주면 vehicle = true 를 같이 켠다(opts.vehicle = false 와는 함께 못 쓴다 — Vehicle.Summon 기본 응답과 5b 진영·단계 도우미가 거기서 온다).
--   더해지는 것: world.farmSnapshot(o?)·farmResultPayload(o?)·fireFarmResult·fireFarmState(Farm.Result·Farm.State 수신)·setFarmSnapshot(Net.invokeServer 가짜 응답 Farm.GetState)·
--   가짜 DataController(world.setFarmUnlocked)·stepClient(없을 때만). Vehicle.Summon 의 가짜 응답은 6a 부품 것(world.setSummonResult)을 그대로 쓴다.
-- ■ 10b단계 확장(opts.build / opts.mod 를 켤 때만. 계약: docs/stages/stage-10b.md §9. 자세한 사용법은 tests/support/BuildWorld.luau·ModWorld.luau 머리말)
--   opts.farm 을 안 주면 farm = true 를 같이 켠다(opts.farm = false 와는 함께 못 쓴다 — 개조 탭이 차고 창 안에 있고 6a 차량·진영 도우미가 거기서 온다). 둘은 따로도, 함께도 켤 수 있다.
--   build 가 더하는 것: world.buildSnapshot·setBuildSnapshot(Build.GetState)·setBuildPlaceResult·setBuildRemoveResult(Build.Place·Build.Remove 가짜 응답)·buildAlarmPayload·fireBuildAlarm(Build.Alarm 수신)·
--     addBuildModel·removeBuildModel(가짜 건설물 Model), 가짜 Player.UserId(비어 있을 때만).
--   mod 가 더하는 것: world.modSnapshot·setModSnapshot(Mod.GetState)·setModInstallResult(Mod.Install 가짜 응답)·addModVehicleModel·setVehicleMods·setMountedWeapon·setCamo(가짜 차량 Attribute).
-- ■ 11단계 확장(opts.radio = true 일 때만. 계약: docs/stages/stage-11.md §9.1. 자세한 사용법은 tests/support/RadioWorld.luau 머리말)
--   다른 부품을 따로 켜지 않는다. 더해지는 것: 가짜 game:GetService("TextChatService")(ChatInputBarConfiguration·RBXGeneral 채널·world.chat.addChannel/removeChannel/target/targetName)·
--   가짜 StarterGui:SetCore(world.chat.notifications/failSetCore)·world.radioSnapshot/setRadioSnapshot/fireRadioState(Radio.GetState·Radio.State)·setRadioResult(Radio.Tune·JoinClanChannel·SetTarget 가짜 응답)·
--   radioTransmits(Radio.Transmit 기록)·setRadioFaction/setRadioPhase(내 Player Attribute).
-- ■ 12단계 확장(opts.quality = true 일 때만. 계약: docs/stages/stage-12-13.md §3.4·§9. 사용: tests/unit/quality/client_quality_sim.spec.luau)
--   다른 부품을 따로 켜지 않는다. 더해지는 것: 가짜 Lighting과 지형 장식 쓰기 감시용 workspace.Terrain,
--   쓰기 기록 world.qualityWrites / world.qualityWritesOf(키), 쓰기 실패 흉내 world.qualityFail[키] = 실패할 횟수(math.huge = 계속).
function ClientWorld.new(opts)
	opts = opts or {}
	local radioOpts = nil
	if opts.radio ~= nil and opts.radio ~= false then
		radioOpts = type(opts.radio) == "table" and opts.radio or {}
	end
	local buildOpts = nil
	if opts.build ~= nil and opts.build ~= false then
		buildOpts = type(opts.build) == "table" and opts.build or {}
	end
	local modOpts = nil
	if opts.mod ~= nil and opts.mod ~= false then
		modOpts = type(opts.mod) == "table" and opts.mod or {}
	end
	if buildOpts ~= nil or modOpts ~= nil then
		if opts.farm == false then
			error(
				"opts.build·opts.mod 는 10a 파밍 부품(opts.farm)이 필요하다: opts.farm = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.farm == nil then
			opts = table.clone(opts)
			opts.farm = true
		end
	end
	local farmOpts = nil
	if opts.farm ~= nil and opts.farm ~= false then
		farmOpts = type(opts.farm) == "table" and opts.farm or {}
		if opts.vehicle == false then
			error(
				"opts.farm 은 6a 부품(opts.vehicle)이 필요하다: opts.vehicle = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.vehicle == nil then
			opts = table.clone(opts)
			opts.vehicle = true
		end
	end
	local destructionOpts = nil
	if opts.destruction ~= nil and opts.destruction ~= false then
		destructionOpts = type(opts.destruction) == "table" and opts.destruction or {}
	end
	local baseOpts = nil
	if opts.base ~= nil and opts.base ~= false then
		baseOpts = type(opts.base) == "table" and opts.base or {}
	end
	local carrierOpts = nil
	if opts.carrier ~= nil and opts.carrier ~= false then
		carrierOpts = type(opts.carrier) == "table" and opts.carrier or {}
		if opts.ship == false or opts.aircraft == false then
			error(
				"opts.carrier 는 7a 함선(opts.ship)·6c 항공(opts.aircraft) 부품이 필요하다: false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.projectile == false then
			error(
				"opts.carrier 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
		opts = table.clone(opts)
		if opts.ship == nil then
			opts.ship = true
		end
		if opts.aircraft == nil then
			opts.aircraft = true
		end
	end
	local shipOpts = nil
	if opts.ship ~= nil and opts.ship ~= false then
		shipOpts = type(opts.ship) == "table" and opts.ship or {}
		if opts.projectile == false then
			error(
				"opts.ship 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
	end
	local aircraftOpts = nil
	if opts.aircraft ~= nil and opts.aircraft ~= false then
		aircraftOpts = type(opts.aircraft) == "table" and opts.aircraft or {}
		if opts.projectile == false then
			error(
				"opts.aircraft 는 6b 부품(opts.projectile)이 필요하다: opts.projectile = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.projectile == nil then
			opts = table.clone(opts)
			opts.projectile = true
		end
	end
	if shipOpts ~= nil and opts.projectile == nil then
		opts = table.clone(opts)
		opts.projectile = true
	end
	local projectileOpts = nil
	if opts.projectile ~= nil and opts.projectile ~= false then
		projectileOpts = type(opts.projectile) == "table" and opts.projectile or {}
		if opts.vehicle == false then
			error(
				"opts.projectile 는 6a 부품(opts.vehicle)이 필요하다: opts.vehicle = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.vehicle == nil then
			opts = table.clone(opts)
			opts.vehicle = true
		end
	end
	local vehicleOpts = nil
	if opts.vehicle ~= nil and opts.vehicle ~= false then
		vehicleOpts = type(opts.vehicle) == "table" and opts.vehicle or {}
		if opts.detectflight == false then
			error(
				"opts.vehicle 는 5b 부품(opts.detectflight)이 필요하다: opts.detectflight = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.detectflight == nil then
			opts = table.clone(opts)
			opts.detectflight = true
		end
	end
	local detectOpts = nil
	if opts.detectflight ~= nil and opts.detectflight ~= false then
		detectOpts = type(opts.detectflight) == "table" and opts.detectflight or {}
		if opts.monster == false then
			error(
				"opts.detectflight 는 괴수 부품(opts.monster)이 필요하다: opts.monster = false 와 함께 쓸 수 없다",
				2
			)
		end
		if opts.monster == nil then
			opts = table.clone(opts)
			opts.monster = true
		end
	end
	local screen = opts.screen or DEFAULT_SCREEN
	local world = {
		now = 0, -- 가짜 시계(초)
		errors = {}, -- 가짜 스레드에서 난 처리되지 않은 오류
		warns = {}, -- 전역 warn 호출
		logs = {}, -- Util/Log 출력 { level, message }
		requests = {}, -- Net.invokeServer 호출 기록 { name, args }
		pending = {}, -- 서버 응답을 기다리며 멈춘 스레드
		deferCalls = 0, -- task.defer 호출 횟수(같은 프레임의 갱신이 합쳐지는지 본다)
		server = {}, -- 서버 흉내: 리모트 이름 → 함수(인자 → 반환값들)
		clientEvents = {}, -- 서버→클라이언트 이벤트: 리모트 이름 → 가짜 시그널
		screen = screen, -- ScreenGui.AbsoluteSize 기본값
		controllers = {}, -- 이름 → 컨트롤러 모듈
		soundEvents = {}, -- 가짜 Sound:Play/Stop 기록 { Action = "Play"|"Stop", Sound, SoundId, Time }(D-395 항공기 경고 소리 시험)
	}
	local sleepers = {} -- { co, wake, args }
	local deferred = {} -- task.defer 로 예약된 함수(프레임 끝에 실행)

	----- 스케줄러(코루틴 + 가짜 시계) -----
	local function runCo(co, ...)
		local ok, result = coroutine.resume(co, ...)
		if not ok then
			table.insert(world.errors, debug.traceback(co, tostring(result)))
		elseif coroutine.status(co) == "suspended" then
			if result == PENDING then
				table.insert(world.pending, co)
			else
				-- task.wait(초) 가 yield 한 값 = 대기 시간. 깨울 때 넘길 인자는 없다.
				table.insert(sleepers, { co = co, wake = world.now + (tonumber(result) or 0), args = { n = 0 } })
			end
		end
	end

	local fakeTask = {
		spawn = function(fn, ...)
			local co = coroutine.create(fn)
			runCo(co, ...)
			return co
		end,
		defer = function(fn, ...)
			world.deferCalls += 1
			table.insert(deferred, { fn = fn, args = table.pack(...) })
		end,
		delay = function(seconds, fn, ...)
			local co = coroutine.create(fn)
			table.insert(sleepers, { co = co, wake = world.now + seconds, args = table.pack(...) })
			return co
		end,
		-- 대기 중인 스레드(delay·wait·서버 응답 대기)를 취소한다. 이미 끝났거나 실행 중이면 아무 일도 없다.
		cancel = function(co)
			for index = #sleepers, 1, -1 do
				if sleepers[index].co == co then
					table.remove(sleepers, index)
				end
			end
			local pendingIndex = table.find(world.pending, co)
			if pendingIndex ~= nil then
				table.remove(world.pending, pendingIndex)
			end
			if coroutine.status(co) == "suspended" then
				coroutine.close(co)
			end
		end,
		wait = function(seconds)
			coroutine.yield(seconds or 0)
			return seconds or 0
		end,
	}

	-- 예약된 task.defer 함수를 모두 실행한다(같은 프레임에 모아 둔 갱신)
	function world.flush()
		while #deferred > 0 do
			local item = table.remove(deferred, 1)
			runCo(coroutine.create(item.fn), table.unpack(item.args, 1, item.args.n))
		end
	end

	----- 시그널(RBXScriptSignal 흉내: 핸들러는 새 스레드에서 즉시 실행) -----
	local connMeta = { __rbxtype = "RBXScriptConnection" }
	connMeta.__index = connMeta
	local sigMeta = {}
	sigMeta.__index = sigMeta

	local function newSignal()
		return setmetatable({ handlers = {} }, sigMeta)
	end

	function sigMeta.Connect(self, fn)
		local connection = setmetatable({ Connected = true, fn = fn, owner = self }, connMeta)
		table.insert(self.handlers, connection)
		return connection
	end

	function connMeta.Disconnect(self)
		self.Connected = false
		local index = table.find(self.owner.handlers, self)
		if index ~= nil then
			table.remove(self.owner.handlers, index)
		end
	end

	function sigMeta.Fire(self, ...)
		local args = table.pack(...)
		for _, connection in table.clone(self.handlers) do
			if connection.Connected then
				runCo(coroutine.create(connection.fn), table.unpack(args, 1, args.n))
			end
		end
	end

	function sigMeta.DisconnectAll(self)
		for _, connection in table.clone(self.handlers) do
			connection.Connected = false
		end
		self.handlers = {}
	end

	function sigMeta.Count(self)
		return #self.handlers
	end

	world.heartbeat = newSignal()

	-- 가짜 시계를 total 초 흘린다. 틱마다 잠든 스레드를 깨우고 지연 호출을 처리하고 Heartbeat 를 쏜다.
	function world.step(total, tick)
		tick = tick or DEFAULT_TICK
		local elapsed = 0
		while elapsed < total - TIME_EPSILON do
			local dt = math.min(tick, total - elapsed)
			world.now += dt
			elapsed += dt
			local due, keep = {}, {}
			for _, sleeper in sleepers do
				if sleeper.wake <= world.now + TIME_EPSILON then
					table.insert(due, sleeper)
				else
					table.insert(keep, sleeper)
				end
			end
			sleepers = keep
			table.sort(due, function(a, b)
				return a.wake < b.wake
			end)
			for _, sleeper in due do
				runCo(sleeper.co, table.unpack(sleeper.args, 1, sleeper.args.n))
			end
			world.flush()
			if world.renderStep ~= nil then
				world.renderStep(dt) -- 4단계: RenderStepped·BindToRenderStep 은 Heartbeat 앞
				world.flush()
			end
			world.heartbeat:Fire(dt)
			world.flush()
		end
	end

	function world.serverTime()
		return SERVER_TIME_BASE + world.now
	end

	-- 아직 깨어나지 않은 delay·wait 스레드 수(취소한 것은 빠진다)
	function world.pendingTimers()
		return #sleepers
	end

	----- 자료형(비교는 값으로) -----
	local dataMeta = {
		__eq = function(a, b)
			for key, value in a do
				if b[key] ~= value then
					return false
				end
			end
			for key in b do
				if a[key] == nil then
					return false
				end
			end
			return true
		end,
	}

	local function data(fields)
		return setmetatable(fields, dataMeta)
	end

	-- Vector2: 값 비교(dataMeta 와 같다) + 4단계 산술(+ - * /)·Magnitude
	local vector2Meta = {
		__eq = dataMeta.__eq,
		__add = function(a, b)
			return setmetatable({ X = a.X + b.X, Y = a.Y + b.Y }, getmetatable(a))
		end,
		__sub = function(a, b)
			return setmetatable({ X = a.X - b.X, Y = a.Y - b.Y }, getmetatable(a))
		end,
		__mul = function(a, b)
			if type(a) == "number" then
				return setmetatable({ X = a * b.X, Y = a * b.Y }, getmetatable(b))
			end
			return setmetatable({ X = a.X * b, Y = a.Y * b }, getmetatable(a))
		end,
		__div = function(a, b)
			return setmetatable({ X = a.X / b, Y = a.Y / b }, getmetatable(a))
		end,
		__index = function(self, key)
			if key == "Magnitude" then
				return math.sqrt(self.X * self.X + self.Y * self.Y)
			end
			return nil
		end,
	}
	local fakeVector2 = {
		new = function(x, y)
			return setmetatable({ X = x or 0, Y = y or 0 }, vector2Meta)
		end,
	}
	world.Vector2 = fakeVector2
	local fakeUDim = {
		new = function(scale, offset)
			return data({ Scale = scale or 0, Offset = offset or 0 })
		end,
	}
	local fakeUDim2 = {
		new = function(xScale, xOffset, yScale, yOffset)
			return data({ XScale = xScale, XOffset = xOffset, YScale = yScale, YOffset = yOffset })
		end,
		fromOffset = function(x, y)
			return data({ XScale = 0, XOffset = x, YScale = 0, YOffset = y })
		end,
		fromScale = function(x, y)
			return data({ XScale = x, XOffset = 0, YScale = y, YOffset = 0 })
		end,
	}
	-- D-383: 연기(Trail·ParticleEmitter) 값. 값을 그대로 담는 가짜(시험이 읽는다)
	local function sequence(...)
		return data({ Args = { ... } })
	end
	local fakeNumberSequence = { new = sequence }
	local fakeColorSequence = { new = sequence }
	local fakeNumberRange = { new = sequence }
	local fakeColor3 = {
		fromRGB = function(r, g, b)
			return data({ R = r, G = g, B = b })
		end,
		new = function(r, g, b)
			return data({ R = r, G = g, B = b })
		end,
	}

	-- Enum.Font.GothamBold 처럼 어떤 이름이든 "Font.GothamBold" 문자열로 돌려준다(값의 종류만 구별하면 된다)
	local fakeEnum = setmetatable({}, {
		__index = function(_, enumName)
			return setmetatable({}, {
				__index = function(_, itemName)
					return enumName .. "." .. itemName
				end,
			})
		end,
	})

	local function fakeTypeof(value)
		if type(value) == "table" then
			local meta = getmetatable(value)
			if meta ~= nil and meta.__rbxtype ~= nil then
				return meta.__rbxtype
			end
		end
		return type(value)
	end

	----- Instance (이름·부모·자식·속성·이벤트·Attribute) -----
	local instanceData = setmetatable({}, { __mode = "k" })
	local instanceMethods = {}
	local instanceMeta = { __rbxtype = "Instance" }
	-- 이벤트처럼 읽히는 이름(처음 읽을 때 가짜 시그널을 만든다)
	local EVENT_NAMES = { Activated = true, Destroying = true, AncestryChanged = true }
	local BASE_PART_CLASSES = { Part = true, MeshPart = true, WedgePart = true }
	-- 실제 엔진처럼 GuiObject 는 기본으로 보인다(Visible = true)
	local function guiObjectDefaults()
		return { Visible = true, LayoutOrder = 0, AbsolutePosition = fakeVector2.new(0, 0) }
	end
	-- 클래스별 기본값(엔진이 계산해 주는 값을 시험이 정한다)
	local classDefaults = {
		ScreenGui = function()
			return { AbsoluteSize = fakeVector2.new(world.screen[1], world.screen[2]) }
		end,
		UIListLayout = function()
			return { AbsoluteContentSize = fakeVector2.new(0, 0) }
		end,
		Frame = guiObjectDefaults,
		TextLabel = guiObjectDefaults,
		TextButton = guiObjectDefaults,
		ScrollingFrame = guiObjectDefaults,
		-- 2b: 클랜 이름 입력 칸. 사용자가 글자를 치는 것은 box.Text = "..." 로 흉내 낸다(GetPropertyChangedSignal("Text") 가 나간다).
		TextBox = function()
			return { Visible = true, LayoutOrder = 0, Text = "" }
		end,
		-- D-395: 소리. Play/Stop 은 아래 instanceMethods 가 world.soundEvents 에 기록하고 IsPlaying 을 바꾼다(재생이 끝나는 것은 흉내 내지 않는다)
		Sound = function()
			return { IsPlaying = false, TimePosition = 0, Looped = false, Volume = 0.5, SoundId = "" }
		end,
	}

	local function setParent(instance, newParent)
		local info = instanceData[instance]
		if info.parent == newParent then
			return
		end
		if info.parent ~= nil then
			local siblings = instanceData[info.parent].children
			table.remove(siblings, table.find(siblings, instance))
		end
		info.parent = newParent
		if newParent ~= nil then
			table.insert(instanceData[newParent].children, instance)
		end
		if world.parentHook ~= nil then
			world.parentHook(instance) -- 5a: 태그 시그널(GetInstanceAddedSignal)이 workspace 에 들어오고 나감을 알아챈다(opts.monster 일 때만 있다)
		end
	end

	local function newInstance(className)
		local instance = {}
		local info = {
			ClassName = className,
			parent = nil,
			children = {},
			props = { Name = className },
			signals = {}, -- 이벤트 이름 → 시그널
			propSignals = {}, -- 속성 이름 → 시그널
			attrs = {},
			attrSignals = {},
			destroyed = false,
		}
		local defaults = classDefaults[className]
		if defaults ~= nil then
			for key, value in defaults() do
				info.props[key] = value
			end
		end
		instanceData[instance] = info
		setmetatable(instance, instanceMeta)
		if world.createHook ~= nil then
			world.createHook(instance, className) -- 5b: 만든 Highlight·제약·Humanoid 를 기록한다(opts.detectflight 일 때만 있다)
		end
		return instance
	end
	world.newInstance = newInstance

	local function lazySignal(map, key)
		local signal = map[key]
		if signal == nil then
			signal = newSignal()
			map[key] = signal
		end
		return signal
	end

	function instanceMeta.__index(self, key)
		local info = instanceData[self]
		if key == "ClassName" then
			return info.ClassName
		elseif key == "Parent" then
			return info.parent
		elseif EVENT_NAMES[key] then
			return lazySignal(info.signals, key)
		end
		local method = instanceMethods[key]
		if method ~= nil then
			return method
		end
		local value = info.props[key]
		if value ~= nil then
			return value
		end
		if key == "Position" and BASE_PART_CLASSES[info.ClassName] and info.props.CFrame ~= nil then
			return info.props.CFrame.Position
		end
		-- 실제 엔진처럼 속성이 아니면 같은 이름의 자식을 돌려준다(button.Count)
		return instanceMethods.FindFirstChild(self, key)
	end

	function instanceMeta.__newindex(self, key, value)
		local info = instanceData[self]
		if key == "Parent" then
			setParent(self, value)
			if world.writeHook ~= nil then
				world.writeHook(self, key, value)
			end
			return
		end
		if key == "Position" and BASE_PART_CLASSES[info.ClassName] then
			local oldFrame = info.props.CFrame or MapWorld.CFrame.identity
			info.props.CFrame = (oldFrame - oldFrame.Position) + value
			key = "CFrame"
			value = info.props.CFrame
		end
		local old = info.props[key]
		info.props[key] = value
		if world.writeHook ~= nil then
			world.writeHook(self, key, value) -- 5b: 속성 쓰기 기록(opts.detectflight 일 때만 있다)
		end
		if old ~= value and info.propSignals[key] ~= nil then
			if opts.deferPropertySignals then
				-- 게시된 게임의 기본 SignalBehavior(Deferred): 속성 변경 신호는 쓰는 줄이 아니라 나중에(world.flush) 핸들러를 실행한다.
				-- 그때의 속성 값은 "신호를 낸 시점"이 아니라 "핸들러가 도는 시점"의 값이다(핸들러는 값을 다시 읽는다).
				local signal = info.propSignals[key]
				table.insert(deferred, {
					fn = function()
						signal:Fire()
					end,
					args = { n = 0 },
				})
			else
				info.propSignals[key]:Fire()
			end
		end
	end

	-- Trail:Clear() 가짜: 부른 횟수를 센다(world.clearCount(instance))
	function instanceMethods.Clear(self)
		local info = instanceData[self]
		info.clears = (info.clears or 0) + 1
	end

	function world.clearCount(instance)
		return instanceData[instance].clears or 0
	end

	-- Sound:Play()/Stop() 가짜(D-395): 기록하고 IsPlaying 을 바꾼다. 소리가 아닌 인스턴스에서 부르면 실제 엔진처럼 오류다.
	local function soundCall(self, action)
		local info = instanceData[self]
		if info.ClassName ~= "Sound" then
			error("attempt to call a nil value (" .. action .. " 는 Sound 에만 있다)", 3)
		end
		info.props.IsPlaying = action == "Play"
		table.insert(
			world.soundEvents,
			{ Action = action, Sound = self, SoundId = info.props.SoundId, Time = world.now }
		)
	end
	function instanceMethods.Play(self)
		soundCall(self, "Play")
	end
	function instanceMethods.Stop(self)
		soundCall(self, "Stop")
	end

	-- 소리 기록(Action 이 있으면 그 동작만). 시험이 읽는다.
	function world.soundLog(action)
		local out = {}
		for _, event in world.soundEvents do
			if action == nil or event.Action == action then
				table.insert(out, event)
			end
		end
		return out
	end

	function instanceMethods.Destroy(self)
		local info = instanceData[self]
		if info.destroyed then
			return
		end
		info.destroyed = true
		if info.signals.Destroying ~= nil then
			info.signals.Destroying:Fire()
		end
		setParent(self, nil)
		for _, child in table.clone(info.children) do
			child:Destroy()
		end
		for _, signal in info.signals do
			signal:DisconnectAll()
		end
		for _, signal in info.propSignals do
			signal:DisconnectAll()
		end
	end

	function instanceMethods.FindFirstChild(self, name, recursive)
		for _, child in instanceData[self].children do
			if child.Name == name then
				return child
			end
		end
		if recursive then
			for _, child in instanceData[self].children do
				local found = instanceMethods.FindFirstChild(child, name, true)
				if found ~= nil then
					return found
				end
			end
		end
		return nil
	end

	function instanceMethods.FindFirstChildOfClass(self, className)
		for _, child in instanceData[self].children do
			if child.ClassName == className then
				return child
			end
		end
		return nil
	end

	-- 실제 엔진처럼 시간이 지나도 없으면 nil(timeout 이 있을 때). 시험에서는 가짜 시계로 기다린다.
	function instanceMethods.WaitForChild(self, name, timeout)
		local waited = 0
		while true do
			local found = instanceMethods.FindFirstChild(self, name)
			if found ~= nil then
				return found
			end
			if timeout == nil then
				error("무한히 기다릴 WaitForChild: " .. name, 2)
			end
			if waited >= timeout - TIME_EPSILON then
				return nil
			end
			coroutine.yield(DEFAULT_TICK)
			waited += DEFAULT_TICK
		end
	end

	function instanceMethods.GetChildren(self)
		return table.clone(instanceData[self].children)
	end

	function instanceMethods.GetDescendants(self)
		local out = {}
		local function walk(instance)
			for _, child in instanceData[instance].children do
				table.insert(out, child)
				walk(child)
			end
		end
		walk(self)
		return out
	end

	function instanceMethods.IsA(self, className)
		local class = instanceData[self].ClassName
		if class == className or className == "Instance" then
			return true
		end
		if className == "BasePart" or className == "PVInstance" then
			return BASE_PART_CLASSES[class] == true
		end
		return false
	end

	function instanceMethods.IsDescendantOf(self, ancestor)
		local current = instanceData[self].parent
		while current ~= nil do
			if current == ancestor then
				return true
			end
			current = instanceData[current].parent
		end
		return false
	end

	function instanceMethods.GetPropertyChangedSignal(self, property)
		return lazySignal(instanceData[self].propSignals, property)
	end

	function instanceMethods.SetAttribute(self, name, value)
		local info = instanceData[self]
		local old = info.attrs[name]
		info.attrs[name] = value
		if old ~= value and info.attrSignals[name] ~= nil then
			info.attrSignals[name]:Fire()
		end
	end

	function instanceMethods.GetAttribute(self, name)
		return instanceData[self].attrs[name]
	end

	function instanceMethods.GetAttributes(self)
		return table.clone(instanceData[self].attrs)
	end

	function instanceMethods.GetAttributeChangedSignal(self, name)
		return lazySignal(instanceData[self].attrSignals, name)
	end

	local fakeInstance = {
		new = function(className, parent)
			if parent ~= nil then
				error("Instance.new 의 두 번째 인자는 금지다(프로젝트 규칙)", 2)
			end
			return newInstance(className)
		end,
	}

	function world.isDestroyed(instance)
		return instanceData[instance].destroyed
	end

	----- 서비스 -----
	world.player = newInstance("Player")
	world.player.Name = "Me"
	world.playerGui = newInstance("PlayerGui")
	if not opts.noPlayerGui then
		world.playerGui.Parent = world.player
	end

	world.uis = { TouchEnabled = opts.touchOnly == true, KeyboardEnabled = opts.touchOnly ~= true }
	-- 가짜 Workspace: Instance 라서 Attribute·시그널을 쓴다(서버가 Workspace Attribute 로 알리는 값을 클라이언트가 읽는 시험용, 3b)
	local fakeWorkspace = newInstance("Workspace")
	fakeWorkspace.GetServerTimeNow = function()
		return world.serverTime()
	end
	world.workspace = fakeWorkspace

	-- 서버가 Workspace Attribute 를 바꾼 것처럼 설정하고 같은 프레임의 갱신까지 처리한다
	function world.setWorkspaceAttr(name, value)
		fakeWorkspace:SetAttribute(name, value)
		world.flush()
	end

	-- script.Parent.Parent:WaitForChild("Ui") 같은 경로 표현을 따라가는 가짜 노드(경로 문자열이 곧 모듈 식별자)
	local function node(path)
		return setmetatable({ __path = path }, {
			__index = function(_, key)
				if key == "Parent" then
					local parentPath = string.match(path, "^(.*)/[^/]+$")
					if parentPath == nil then
						return nil
					end
					return node(parentPath)
				elseif key == "WaitForChild" or key == "FindFirstChild" then
					return function(_self, name)
						return node(path .. "/" .. name)
					end
				end
				return nil
			end,
		})
	end

	local playersService = { LocalPlayer = world.player }
	local runService = { Heartbeat = world.heartbeat }
	local services = {
		GuiService = { ReducedMotionEnabled = false },
		Players = playersService,
		ReplicatedStorage = node("RS"),
		RunService = runService,
		UserInputService = world.uis,
		Workspace = fakeWorkspace,
	}
	-- 12단계(opts.quality = true): Lighting 쓰기를 기록한다. Terrain은 프리셋이 접근하지 않는지 확인한다.
	if opts.quality ~= nil and opts.quality ~= false then
		local function newGuarded(initial)
			local store = table.clone(initial)
			return setmetatable({}, {
				__index = store,
				__newindex = function(_self, key, value)
					local remaining = world.qualityFail[key] or 0
					if remaining > 0 then
						world.qualityFail[key] = remaining - 1
						table.insert(world.qualityWrites, { key = key, value = value, ok = false })
						error("가짜 쓰기 실패: " .. tostring(key), 2)
					end
					table.insert(world.qualityWrites, { key = key, value = value, ok = true })
					store[key] = value
				end,
			})
		end
		world.qualityWrites = {} -- { key, value, ok } 쓰기 시도 기록(성공·실패 모두)
		world.qualityFail = {} -- 키 → 앞으로 실패할 쓰기 횟수(math.huge = 계속)
		world.lighting = newGuarded({ GlobalShadows = true, FogEnd = 100000 })
		world.terrain = newGuarded({ Decoration = true }) -- Studio에서 수동으로 켠 장소를 재현
		world.qualityFail.Decoration = math.huge -- Roblox에서 스크립트 쓰기가 차단된다
		services.Lighting = world.lighting
		fakeWorkspace.Terrain = world.terrain
		function world.qualityWritesOf(key)
			local list = {}
			for _, entry in world.qualityWrites do
				if entry.key == key then
					table.insert(list, entry)
				end
			end
			return list
		end
	end

	local fakeGame = {
		GetService = function(_self, name)
			local service = services[name]
			if service == nil then
				error("가짜 game:GetService 에 없는 서비스: " .. tostring(name), 2)
			end
			return service
		end,
	}

	----- Net 가짜: 서버 흉내는 world.server[리모트 이름] 에 함수를 넣어서 정한다 -----
	world.net = {
		invokeServer = function(name, ...)
			local args = table.pack(...)
			table.insert(world.requests, { name = name, args = args })
			local handler = world.server[name]
			if handler == nil then
				error("서버 핸들러가 없다: " .. tostring(name))
			end
			return handler(table.unpack(args, 1, args.n))
		end,
		onClientEvent = function(name, handler)
			return lazySignal(world.clientEvents, name):Connect(handler)
		end,
		-- 4단계: 클라이언트→서버 이벤트(응답 없음). 기록은 world.firedServer(이름), 서버 흉내는 world.serverEvents[이름](선택)
		fireServer = function(name, ...)
			world.fireServerFromNet(name, ...)
		end,
	}

	-- 4단계 전투 시험 부품(입력·카메라·Raycast·RenderStepped·로컬 캐릭터·fireServer 기록)
	CombatWorld.installClient(world, {
		newInstance = newInstance,
		newSignal = newSignal,
		spawn = fakeTask.spawn,
		flush = function()
			world.flush()
		end,
		workspace = fakeWorkspace,
		uis = world.uis,
		runService = runService,
		playersService = playersService,
		player = world.player,
		Vector2 = fakeVector2,
		Enum = fakeEnum,
		screen = function()
			return world.screen
		end,
		loadShared = function(name)
			return world.loadShared(name)
		end,
	})

	-- 5단계(5a) 괴수 시험 부품(CollectionService·Player 줌 거리·마우스 왼쪽·카메라 방향·괴수 캐릭터). 켜지 않으면 아무것도 바뀌지 않는다.
	if opts.monster ~= nil and opts.monster ~= false then
		MonsterWorld.installClient(world, {
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			instanceMethods = instanceMethods,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			player = world.player,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 5단계(5b) 감지 공유·비행 시험 부품(괴수 부품 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if detectOpts ~= nil then
		DetectFlightWorld.installClient(world, {
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			instanceMethods = instanceMethods,
			classDefaults = classDefaults,
			Enum = fakeEnum,
			uis = world.uis,
			player = world.player,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 6단계(6a) 차량 시험 부품(5b 부품 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if vehicleOpts ~= nil then
		VehicleWorld.installClient(world, {
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			instanceMethods = instanceMethods,
			classDefaults = classDefaults,
			basePartClasses = BASE_PART_CLASSES,
			Enum = fakeEnum,
			player = world.player,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 6단계(6b) 투사체 시험 부품(6a 차량 부품 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if projectileOpts ~= nil then
		ProjectileWorld.installClient(world, {
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			instanceMethods = instanceMethods,
			classDefaults = classDefaults,
			eventNames = EVENT_NAMES,
			Enum = fakeEnum,
			uis = world.uis,
			player = world.player,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 6단계(6c) 항공 시험 부품(6b 투사체 부품 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if aircraftOpts ~= nil then
		AircraftWorld.installClient(world, aircraftOpts, {
			newInstance = newInstance,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			instanceMethods = instanceMethods,
			Enum = fakeEnum,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 7단계(7a) 함선 시험 부품(6b 투사체 부품 뒤, 6c 와 함께 켜면 그 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if shipOpts ~= nil then
		ShipWorld.installClient(world, shipOpts, {
			newInstance = newInstance,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			Enum = fakeEnum,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 7단계(7b) 항모 갑판 시험 부품(7a 함선 부품 뒤). 켜지 않으면 아무것도 바뀌지 않는다.
	if carrierOpts ~= nil then
		CarrierWorld.installClient(world, carrierOpts, {
			newInstance = newInstance,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			Enum = fakeEnum,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 8단계 기지 알림 시험 부품. 켜지 않으면 아무것도 바뀌지 않는다.
	if baseOpts ~= nil then
		BaseWorld.installClient(world, baseOpts, {
			newInstance = newInstance,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			Enum = fakeEnum,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 10단계(10a) 파밍 시험 부품(6a 차량 부품 뒤 — Vehicle.Summon 기본 응답 위에 얹는다). 켜지 않으면 아무것도 바뀌지 않는다.
	if farmOpts ~= nil then
		FarmWorld.installClient(world, farmOpts, {
			controllers = opts.controllers,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 10단계(10b) 건설·개조 시험 부품(10a 파밍 클라이언트 부품 뒤 — Farm.* 기본 응답 위에 얹는다). 켜지 않으면 아무것도 바뀌지 않는다.
	if buildOpts ~= nil then
		BuildWorld.installClient(world, buildOpts, {
			controllers = opts.controllers,
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end
	if modOpts ~= nil then
		ModWorld.installClient(world, modOpts, {
			controllers = opts.controllers,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 11단계 무전 시험 부품(TextChatService·StarterGui·Radio.* 가짜 응답). 켜지 않으면 아무것도 바뀌지 않는다.
	if radioOpts ~= nil then
		RadioWorld.installClient(world, radioOpts, {
			newInstance = newInstance,
			newSignal = newSignal,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			game = fakeGame,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 9단계(9a) 건물 잔해 시험 부품. 켜지 않으면 아무것도 바뀌지 않는다.
	if destructionOpts ~= nil then
		DestructionWorld.installClient(world, destructionOpts, {
			newInstance = newInstance,
			flush = function()
				world.flush()
			end,
			workspace = fakeWorkspace,
			services = services,
			Enum = fakeEnum,
			isDestroyed = function(instance)
				return world.isDestroyed(instance)
			end,
			loadShared = function(name)
				return world.loadShared(name)
			end,
		})
	end

	-- 서버가 (본인에게) 이벤트를 쏜다. 아직 구독하지 않았다면 시험 오류.
	function world.fire(name, ...)
		local signal = world.clientEvents[name]
		if signal == nil then
			error("아직 구독하지 않은 이벤트: " .. tostring(name), 2)
		end
		signal:Fire(...)
		world.flush()
	end

	-- 대기 중인(world.server 핸들러가 PENDING 으로 멈춘) 요청에 응답한다
	function world.respond(...)
		local co = table.remove(world.pending, 1)
		assert(co ~= nil, "응답을 기다리는 요청이 없다")
		runCo(co, ...)
		world.flush()
	end

	-- 지정한 이름의 요청 기록만 모은다
	function world.requestsTo(name)
		local out = {}
		for _, request in world.requests do
			if request.name == name then
				table.insert(out, request)
			end
		end
		return out
	end

	----- 진짜 모듈 로딩(처음 require 될 때 읽는다) -----
	local function loadChunk(path, env)
		local chunk = luau.load(fs.readFile(path), { debugName = "@" .. path, environment = env })
		return chunk()
	end

	-- Config 섹션 표: 파일마다 새로 읽으므로 시험이 마음대로 고쳐도 다른 세계에 영향이 없다(집계 Config 는 얼리지만 여기서는 얼리지 않는다)
	world.config = {}
	for _, fileName in fs.readDir(CONFIG_DIR) do
		local section = string.match(fileName, "^(.+)%.luau$")
		if section ~= nil and section ~= "init" then
			world.config[section] = loadChunk(CONFIG_DIR .. "/" .. fileName, {})
		end
	end
	if opts.config ~= nil then
		opts.config(world.config)
	end

	local registry = {}
	local overrides = {}
	local makeEnv

	local function resolvePath(requestedPath)
		local relative = string.match(requestedPath, "^" .. SHARED_PREFIX .. "(.+)$")
		if relative ~= nil then
			return "src/shared/" .. relative .. ".luau"
		end
		relative = string.match(requestedPath, "^" .. CLIENT_PREFIX .. "(.+)$")
		if relative ~= nil then
			return "src/client/" .. relative .. ".luau"
		end
		return nil
	end

	local function requireModule(requestedPath)
		local found = registry[requestedPath]
		if found ~= nil then
			return found
		end
		local override = overrides[requestedPath]
		if override ~= nil then
			registry[requestedPath] = override
			return override
		end
		local filePath = resolvePath(requestedPath)
		if filePath == nil or not fs.isFile(filePath) then
			error("알 수 없는 모듈: " .. tostring(requestedPath), 3)
		end
		local loaded = loadChunk(filePath, makeEnv(requestedPath))
		registry[requestedPath] = loaded
		return loaded
	end

	function makeEnv(scriptPath)
		return {
			typeof = fakeTypeof,
			task = fakeTask,
			game = fakeGame,
			workspace = fakeWorkspace,
			script = node(scriptPath),
			Instance = fakeInstance,
			Enum = fakeEnum,
			UDim = fakeUDim,
			UDim2 = fakeUDim2,
			Vector2 = fakeVector2,
			Color3 = fakeColor3,
			NumberSequence = fakeNumberSequence,
			ColorSequence = fakeColorSequence,
			NumberRange = fakeNumberRange,
			Vector3 = MapWorld.Vector3,
			Vector3int16 = MapWorld.Vector3int16,
			CFrame = MapWorld.CFrame,
			Region3 = MapWorld.Region3,
			Region3int16 = MapWorld.Region3int16,
			RaycastParams = world.RaycastParams,
			warn = function(...)
				table.insert(world.warns, joinArgs(...))
			end,
			require = function(requested)
				return requireModule(requested.__path)
			end,
		}
	end

	-- 공용 모듈 하나를 (필요하면 읽어서) 돌려준다. 예) world.loadShared("Logic/ShopUiState")
	function world.loadShared(name)
		return requireModule(SHARED_PREFIX .. name)
	end

	-- 소스 문자열을 클라이언트 모듈과 같은 가짜 환경에서 실행해 반환값을 돌려준다(전역 workspace·task·Vector3 등을 직접 시험할 때)
	function world.runSource(source)
		local chunk = luau.load(source, { debugName = "runSource", environment = makeEnv("Client/RunSource") })
		return chunk()
	end

	-- 클라이언트 모듈(View 등) 하나를 (필요하면 읽어서) 돌려준다. 예) world.loadClient("Ui/ShopView") — 컨트롤러 없이 View 만 같은 세계에 만들 때(2b: 상점 버튼과의 겹침 시험)
	function world.loadClient(name)
		return requireModule(CLIENT_PREFIX .. name)
	end

	registry[SHARED_PREFIX .. "Net"] = world.net
	if opts.overrides ~= nil then
		for name, value in opts.overrides(world) do
			overrides[SHARED_PREFIX .. name] = value
		end
	end

	-- D-395: 클라이언트 모듈 대신 쓸 값(이름 = src/client 아래 경로, 확장자 없이). 예) clientOverrides = function(world) return { ["Ui/CoordinationLayout"] = stub } end
	-- HUD 빈자리 탐색(CoordinationLayout)은 세계마다 처음 쓸 때 약 9초가 걸려서, 배치가 시험 대상이 아닌 스펙은 가짜 배치로 바꿔 시간을 줄인다.
	if opts.clientOverrides ~= nil then
		for name, value in opts.clientOverrides(world) do
			overrides[CLIENT_PREFIX .. name] = value
		end
	end

	local log = world.loadShared("Util/Log")
	log.setLevel("Debug")
	log.setSink(function(level, message)
		table.insert(world.logs, { level = level, message = message })
	end)

	-- 컨트롤러: 부트스트랩(init.client.luau)처럼 Priority 오름차순(같으면 이름순)으로 Init → Start
	local order = {}
	for _, name in opts.controllers or {} do
		local controller = requireModule(CLIENT_PREFIX .. "Controllers/" .. name)
		world.controllers[controller.Name or name] = controller
		table.insert(order, { name = controller.Name or name, priority = controller.Priority or DEFAULT_PRIORITY })
	end
	table.sort(order, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		return a.name < b.name
	end)

	----- 수명주기와 조회 도우미 -----
	-- Init 은 그 자리에서(대기 금지), Start 는 컨트롤러마다 별도 스레드에서
	function world.init()
		world.ctx = { Config = world.config, Controllers = world.controllers }
		for _, entry in order do
			local init = world.controllers[entry.name].Init
			if init then
				init(world.ctx)
			end
		end
		world.flush()
	end

	function world.start()
		for _, entry in order do
			local start = world.controllers[entry.name].Start
			if start then
				fakeTask.spawn(start, world.ctx)
			end
		end
		world.flush()
	end

	-- Init + Start 를 한 번에
	function world.boot()
		world.init()
		world.start()
	end

	function world.gui(guiName)
		return world.playerGui:FindFirstChild(guiName)
	end

	-- 화면(ScreenGui guiName) 안의 요소를 "Backdrop.Panel.Scroll.Row_X.Button" 처럼 이름 경로로 찾는다.
	-- 직계 자식에 없으면 후손에서 이름으로 찾는다(예: "OpenButton" 은 Hud 틀 안에 있어도 그 이름만으로 찾는다).
	function world.get(guiName, path)
		local current = world.gui(guiName)
		if current == nil then
			error("화면(ScreenGui)이 없다: " .. guiName, 2)
		end
		for part in string.gmatch(path, "[^%.]+") do
			local found = current:FindFirstChild(part)
			if found == nil then
				for _, descendant in current:GetDescendants() do
					if descendant.Name == part then
						found = descendant
						break
					end
				end
			end
			current = found
			if current == nil then
				error("화면에 없는 요소: " .. guiName .. "." .. path, 2)
			end
		end
		return current
	end

	-- 내 Player Attribute 를 서버가 바꾼 것처럼 설정하고 같은 프레임의 갱신까지 처리한다
	function world.setAttr(name, value)
		world.player:SetAttribute(name, value)
		world.flush()
	end

	-- 버튼을 누른다(Activated). 같은 프레임의 갱신까지 처리한다.
	function world.click(instance)
		instance.Activated:Fire()
		world.flush()
	end

	function world.heartbeatCount()
		return world.heartbeat:Count()
	end

	function world.logCount(level, text)
		local count = 0
		for _, entry in world.logs do
			if (level == nil or entry.level == level) and string.find(entry.message, text, 1, true) ~= nil then
				count += 1
			end
		end
		return count
	end

	return world
end

return ClientWorld
