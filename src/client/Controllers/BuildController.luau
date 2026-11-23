--!strict
-- [Roblox · 클라이언트] 민간인 건설 컨트롤러 (Priority 79, FarmController 78 뒤). 계약: docs/stages/stage-10b.md §3.9·§6·§7, 결정 D-277·D-278.
-- 사양: "건설(민간인만): 벽, 경보 장치 2종 … 경보가 울리면 설치자와 같은 클랜원에게 알림과 소리를 보낸다." "서버 권한: 건설은 서버에서만 확정한다." "PC 와 모바일 모두 지원(건설 버튼 포함)."
-- 하는 일: (1) 민간인(살아 있을 때)에게만 '건설' 열기 버튼(차고 열기 버튼 바로 아래, PC 는 F 키)을 보이고, 누르면 종류 선택 창을 연다. 창이 열려 있거나 건설 모드인 동안 서버의 Build.GetState 스냅샷(종류별 개수·쿨다운)을
--              열 때와 SnapshotPollSeconds 마다 조회한다.
--          (2) 종류를 고르면 건설 모드: 로컬 고스트(회색 반투명 박스, 색 = BuildUiState.ghostCompute — 서버 판정의 근사일 뿐)와 막대(회전·설치·철거·취소, 화면 아래 가운데. PC 도 같은 버튼을 보이고 키 C 설치·T 회전·Y 철거 모드로도 된다).
--              고스트 위치 = PC 는 마우스 조준 지면 점, 터치는 앞 GhostForward(BuildUiState.ghostPoint). 설치 = Net.invokeServer(Build.Place, 종류, x, z, yaw) — y·HP·소유자는 보내지 않는다(서버가 지면 Raycast 로 정한다).
--              철거 모드 = 조준 Raycast 에서 Attr.BuildId 가 있는 내 건설물 → Net.invokeServer(Build.Remove, id). 결과 코드는 문구로 보이고 곧바로 스냅샷을 다시 조회한다.
--          (3) 서버의 Build.Alarm(설치자 + 같은 클랜 온라인 멤버에게만 온다)을 받아 형식을 검증하고(BuildUiState.parseAlarm) 방향·거리 토스트로 올린다.
--              Config.Build.Alarm.Sounds[종류].SoundId 가 빈 문자열이 아니면 로컬 소리도 낸다(비면 시각 알림만).
-- 하지 않는 일: 설치·철거·경보 판정(서버 BuildService 가 전부 다시 검증한다 — 고스트 색·비활성 버튼은 표시·편의일 뿐), 표시 규칙(Logic/BuildUiState), 화면 구성(Ui/BuildMenuView·BuildGhostView·BuildToastView).
-- 공개: getToastRects()(지금 보이는 경보 토스트 줄의 자리 — FarmController 가 파밍 토스트를 겹치지 않게 놓으려고 읽는다), closeAll()(건설 창·모드 닫기 — 차고 창이 열릴 때 FarmController 가 부른다.
--       반대로 건설 창을 열 때는 ctx.Controllers.FarmController.closeWindow() 를 부른다. 새로 여는 쪽이 이긴다 — 같은 층 모달이 겹치지 않는다). 시험용 getMenuView·getToastView·getGhostView·getState.
--
-- 수명주기: Init 에서 View·입력·Attribute 구독·정리를 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 View 를 만든다.
--          Net.onClientEvent 는 서버가 리모트를 만들 때까지 기다리므로 Init 이 아니라 Start 에서 별도 스레드로 연결한다(FarmController 와 같다. profile_write_window 가 Init 의 대기를 잡는다).
-- 갱신: 이벤트가 있을 때만(task.defer 로 같은 프레임의 변경을 한 번에). Heartbeat 연결은 "메뉴 창이 열려 있거나 건설 모드이거나 토스트가 하나 이상 있는 동안만" 하나(고스트 갱신·조회 누적기·토스트 만료)이고 모두 없으면 끊는다.
-- 시계: 토스트 나이·쿨다운은 workspace:GetServerTimeNow() 로 잰다(FarmController 와 같은 결정).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local HudLayout = require(Shared:WaitForChild("Logic"):WaitForChild("HudLayout"))
local CombatUiState = require(Shared:WaitForChild("Logic"):WaitForChild("CombatUiState"))
local MonsterSelectState = require(Shared:WaitForChild("Logic"):WaitForChild("MonsterSelectState"))
local VehicleWeaponHudState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleWeaponHudState"))
local AircraftHudState = require(Shared:WaitForChild("Logic"):WaitForChild("AircraftHudState"))
local ShipHudState = require(Shared:WaitForChild("Logic"):WaitForChild("ShipHudState"))
local SpawnChoiceUiState = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnChoiceUiState"))
local RadioUiState = require(Shared:WaitForChild("Logic"):WaitForChild("RadioUiState"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Net = require(Shared:WaitForChild("Net"))
local BaseUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BaseUiState"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local BuildKinds = require(Shared:WaitForChild("Data"):WaitForChild("BuildKinds"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local BuildGhostView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("BuildGhostView"))
local BuildMenuView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("BuildMenuView"))
local BuildToastView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("BuildToastView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Toast = { Key: string, Text: string, At: number }
type Rect = BaseUiState.Rect

-- 마지막으로 계산한 고스트 판정(시험·설치 요청이 읽는다)
type GhostState = { Kind: string, X: number, Z: number, Yaw: number, Valid: boolean, Code: string }

type State = {
	player: Player,
	hudCtx: any?, -- HudLayout 문맥(처음 쓸 때 만든다)
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	controllers: { [string]: any }, -- 다른 컨트롤러(FarmController.closeWindow 만 부른다. 없을 수 있다)
	config: any, -- 집계 Config
	buildCfg: any, -- Config.Build
	clientCfg: any, -- Config.Build.Client
	menuUi: any, -- Config.Ui.BuildMenu
	toastUi: any, -- Config.Ui.BuildToast
	keys: { Open: EnumItem, Place: EnumItem, Rotate: EnumItem, Demolish: EnumItem },
	keyNames: { Open: string, Place: string, Rotate: string, Demolish: string },
	waitTimeout: number,
	pollSeconds: number,
	resultClearSeconds: number,
	toastSeconds: number,
	maxVisible: number,
	ghostSeconds: number,
	soundMaxSeconds: number, -- 경보 소리 Sound 가 남아 있을 수 있는 최대 시간(Ended 가 오지 않을 때의 상한)
	menuView: BuildMenuView.View?,
	toastView: BuildToastView.View?,
	ghostView: BuildGhostView.View?,
	toasts: { Toast }, -- 오래된 것이 앞
	toastRects: { Rect }, -- 마지막으로 그린 경보 토스트 줄의 자리(배율 적용 전 px)
	nextToastKey: number,
	snapshot: BuildUiState.Snapshot?, -- 채택한 가장 새로운 서버 스냅샷(창·모드가 모두 닫히면 비운다)
	lastSeq: number?,
	result: { Code: string, Ok: boolean, At: number, Removed: boolean? }?,
	resultToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	open: boolean, -- 종류 선택 창이 열려 있다
	selected: string?, -- 설치할 종류(건설 모드)
	demolish: boolean, -- 철거 모드
	yaw: number, -- 고스트 방향(도)
	ghost: GhostState?, -- 마지막 고스트 판정(설치 모드에서만)
	busy: boolean, -- 설치·철거 요청이 서버 응답을 기다리는 중(중복 방지)
	fetching: boolean, -- 주기 조회가 서버 응답을 기다리는 중
	pollAccumulator: number,
	ghostAccumulator: number,
	mobile: boolean, -- 터치 UI 판정
	heartbeat: RBXScriptConnection?,
	refreshQueued: boolean,
	cameraConnection: RBXScriptConnection?,
	rayParams: RaycastParams,
	destroyed: boolean,
}

local LOG_TAG = "Build"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 결과 코드. Config.Strings.Build.Results.Error 와 같은 이름.
local CODE_ERROR = "Error"
local CODE_OK = "Ok"
-- 철거 모드에서 조준한 것이 없을 때·남의 것일 때 쓰는 결과 코드(Strings.Build.Results 의 서버 코드와 같은 이름)
local CODE_NOT_FOUND = "NotFound"
local CODE_NOT_OWNER = "NotOwner"

-- BuildUiState.GhostCode → Strings.Build.Results 키(서버 BuildPlacement.Code 와 같은 이름). Full = 그 종류의 개수 상한.
local GHOST_RESULT_CODES: { [string]: string } = {
	[BuildUiState.GhostCode.Full] = "KindLimit",
	[BuildUiState.GhostCode.TooFar] = "TooFar",
	[BuildUiState.GhostCode.NoGround] = "NoGround",
	[BuildUiState.GhostCode.Water] = "Water",
	[BuildUiState.GhostCode.Steep] = "Steep",
}

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config 수치 읽기(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"BuildController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

local function keyOf(client: any, key: string): (EnumItem, string)
	local name: any = client[key]
	assert(
		Validate.string(name, nil, 1),
		"BuildController: Config.Build.Client." .. key .. " 는 키 이름 문자열이어야 한다"
	)
	local ok, item = pcall(function()
		return (Enum.KeyCode :: any)[name]
	end)
	assert(
		ok and item ~= nil,
		"BuildController: Config.Build.Client." .. key .. " 가 Enum.KeyCode 에 없다: " .. tostring(name)
	)
	return item, name :: string
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

-- 터치 UI 를 켤지 판정: 터치가 가능하면 키보드·마우스 연결 여부와 관계없이 표시(다른 컨트롤러와 같은 규칙)
-- 12단계: 토스트가 피할 HUD 를 정하려고 내 상태(살아 있음·좌석에 앉음·항공기/함선·건설 모드)를 읽는다. HudLayout.toastRows 가 이 상태에서 보이는 HUD 를 모두 피한다.
local function liveHudState(player: Player, buildMode: boolean): any
	local character = player.Character
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	local seat: any = if humanoid ~= nil then humanoid.SeatPart else nil
	local vehicleClass: string? = nil
	if seat ~= nil then
		vehicleClass = "Ground"
		local node: any = seat.Parent
		while node ~= nil and node:GetAttribute(Names.Attr.VehicleId) == nil do
			node = node.Parent
		end
		local vehicleId: any = if node ~= nil then node:GetAttribute(Names.Attr.VehicleId) else nil
		local info: any = if type(vehicleId) == "string" then (VehiclesData.Info :: any)[vehicleId] else nil
		if type(info) == "table" and type(info.Class) == "string" then
			vehicleClass = info.Class
		end
	end
	return {
		Alive = player:GetAttribute(Names.Attr.SpawnPhase) == SpawnFlow.Phase.Alive,
		Seated = seat ~= nil,
		VehicleClass = vehicleClass,
		BuildMode = buildMode,
	}
end

-- HudLayout 문맥(처음 쓸 때 만든다)
local function hudContext(s: State): any
	local ctx = s.hudCtx
	if ctx == nil then
		ctx = HudLayout.contextFor(s.config, {
			MapLoadingState = MapLoadingState,
			CombatUiState = CombatUiState,
			MonsterSelectState = MonsterSelectState,
			VehicleUiState = VehicleUiState,
			VehicleWeaponHudState = VehicleWeaponHudState,
			AircraftHudState = AircraftHudState,
			ShipHudState = ShipHudState,
			SpawnChoiceUiState = SpawnChoiceUiState,
			BuildUiState = BuildUiState,
			RadioUiState = RadioUiState,
			BaseUiState = BaseUiState,
		})
		s.hudCtx = ctx
	end
	return ctx
end

-- 토스트 ScreenGui 가 쓰는 UIScale(터치 판정에 따른 Platform 배율)
local function uiScaleOf(s: State, mobile: boolean): number
	local platform: any = s.config.Platform
	local entry: any = if mobile then platform.Mobile else platform.Pc
	return entry.UiScale
end

local function isMobile(): boolean
	return UserInputService.TouchEnabled
end

local function readString(instance: Instance, attribute: string): string?
	local value = instance:GetAttribute(attribute)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- 내 캐릭터의 HumanoidRootPart. 없으면 nil.
local function characterRoot(s: State): BasePart?
	local character = s.player.Character
	if character == nil then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function inMode(s: State): boolean
	return s.selected ~= nil or s.demolish
end

-- 메뉴 창이 열려 있거나 건설 모드인가(스냅샷 조회·Heartbeat 가 필요하다)
local function engaged(s: State): boolean
	return s.open or inMode(s)
end

----------------------------------------------------------------------
-- 메뉴 상태
----------------------------------------------------------------------

local syncHeartbeat: (s: State) -> () -- 아래에서 정의
local refreshToasts: (s: State) -> ()

-- 지금 메뉴 상태(BuildUiState.menuCompute). 서버 값(진영·스폰 단계·스냅샷)과 로컬 값(선택·마지막 결과)으로 계산한다.
local function computeMenu(s: State, now: number): BuildUiState.MenuViewModel
	return BuildUiState.menuCompute({
		Faction = readString(s.player, Names.Attr.Faction),
		CivilianFaction = Names.Faction.Civilian,
		Phase = readString(s.player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		Registry = BuildKinds,
		Cfg = s.buildCfg,
		Strings = s.config.Strings,
		Costs = BuildUiState.costsFromConfig(s.config), -- D-409: 종류별 건설비를 Config.Build.CostSource 에서 자동으로 읽는다
		Snapshot = s.snapshot,
		Selected = s.selected,
		Demolish = s.demolish,
		Now = now,
		Result = s.result,
		ResultClearSeconds = s.resultClearSeconds,
		IsTouch = s.mobile,
		Keys = s.keyNames,
	})
end

-- 막대에 보일 버튼(왼쪽부터). 철거 모드에는 회전이 없다.
local function barNames(s: State): { string }
	if s.demolish then
		return { "Place", "Demolish", "Cancel" }
	elseif s.selected ~= nil then
		return { "Rotate", "Place", "Demolish", "Cancel" }
	end
	return {}
end

-- 고스트 View 를 숨기고 판정을 지운다.
local function hideGhost(s: State)
	s.ghost = nil
	local view = s.ghostView
	if view ~= nil then
		view:Hide()
	end
end

local updateGhost: (s: State) -> ()

-- 서버 값 + 로컬 상태로 메뉴·막대를 계산해서 View 에 반영한다.
local function refreshMenu(s: State)
	local view = s.menuView
	if view == nil or s.destroyed then
		return
	end
	local viewModel = computeMenu(s, serverNow())
	if not viewModel.ButtonVisible and (engaged(s) or s.snapshot ~= nil) then
		-- 민간인이 아니게 되었거나 죽었다: 창·건설 모드·고스트·조회를 모두 닫는다
		s.open = false
		s.selected = nil
		s.demolish = false
		s.snapshot = nil
		hideGhost(s)
		view:SetOpen(false)
		syncHeartbeat(s)
	end
	view:Render(viewModel)
	local names = barNames(s)
	view:RenderBar({
		Names = names,
		Demolish = s.demolish,
		Text = if #names == 0 then "" else (viewModel.MessageText or viewModel.HintText),
		TextIsError = viewModel.MessageText ~= nil and viewModel.MessageIsError,
	})
	refreshToasts(s) -- 막대·막대 위 한 줄이 생기고 사라지면 경보 토스트의 빈자리도 달라진다
end

local function closeMenu(s: State)
	s.open = false
	local view = s.menuView
	if view ~= nil then
		view:SetOpen(false)
	end
end

-- 건설 모드(종류 선택·철거)를 끝낸다. 창도 닫는다. 낡은 스냅샷을 비운다.
local function exitAll(s: State)
	s.open = false
	s.selected = nil
	s.demolish = false
	s.snapshot = nil
	hideGhost(s)
	local view = s.menuView
	if view ~= nil then
		view:SetOpen(false)
	end
	syncHeartbeat(s)
	refreshMenu(s)
end

-- 새로 받은 스냅샷(조회 응답)을 형식·Seq 규칙으로 채택한다. 형식이 틀리거나 낡은 값, 창·모드가 닫힌 뒤의 값은 무시한다. 채택했으면 true.
local function adoptSnapshot(s: State, raw: any): boolean
	if s.destroyed or not engaged(s) then
		return false
	end
	local snapshot = BuildUiState.parseSnapshot(s.clientCfg, BuildKinds, raw)
	if snapshot == nil or not BuildUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return false
	end
	s.lastSeq = snapshot.Seq
	s.snapshot = snapshot
	return true
end

-- 스냅샷을 한 번 조회해서 채택한다(서버 호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 대기(yield)하므로 별도 스레드에서 부른다.
local function fetchSnapshot(s: State)
	local ok, result = pcall(Net.invokeServer, Names.Remote.BuildGetState)
	if not ok then
		Log.warn(LOG_TAG, "건설 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptSnapshot(s, result) then
		refreshMenu(s)
		if s.selected ~= nil then
			updateGhost(s) -- 개수가 바뀌었을 수 있다(상한에 차면 고스트가 빨갛게)
		end
	end
end

local function canUseBuild(s: State): boolean
	return computeMenu(s, serverNow()).ButtonVisible
end

local function openMenu(s: State)
	local view = s.menuView
	if view == nil or s.destroyed or s.open or inMode(s) then
		return
	end
	if not canUseBuild(s) then
		return -- 민간인이 아니거나 죽었다
	end
	-- 차고 창과 같은 층(DisplayOrder)의 가운데 모달이라 한 번에 하나만 연다: 새로 여는 쪽이 이긴다(차고가 열려 있으면 닫는다)
	local farm: any = s.controllers.FarmController
	if type(farm) == "table" and type(farm.closeWindow) == "function" then
		farm.closeWindow()
	end
	local shop = s.controllers.ShopController
	if shop and type(shop.closeWindow) == "function" then
		shop.closeWindow()
	end
	local refinery: any = s.controllers.RefineryController
	if type(refinery) == "table" and type(refinery.closeWindow) == "function" then
		refinery.closeWindow() -- D-403: 정제소 창도 같은 층의 모달이다
	end
	s.open = true
	s.result = nil
	s.pollAccumulator = 0
	view:SetOpen(true)
	refreshMenu(s)
	syncHeartbeat(s)
	task.spawn(fetchSnapshot, s) -- 열자마자 한 번 조회한다
end

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refreshMenu(s)
		refreshToasts(s)
	end)
end

----------------------------------------------------------------------
-- 조준·고스트
----------------------------------------------------------------------

-- Raycast 제외 목록: 내 캐릭터·고스트·(제외할 때) 건설물 폴더와 차량 폴더(서버 지면 Raycast 와 같은 제외).
local function setRayFilter(s: State, excludeBuilds: boolean)
	local ignored: { Instance } = {}
	local character = s.player.Character
	if character ~= nil then
		table.insert(ignored, character)
	end
	local ghostView = s.ghostView
	if ghostView ~= nil then
		table.insert(ignored, ghostView:GetPart())
	end
	if excludeBuilds then
		for _, folderName in { Names.Folder.PlayerBuilds, Names.Folder.Vehicles } do
			local folder = workspace:FindFirstChild(folderName)
			if folder ~= nil then
				table.insert(ignored, folder)
			end
		end
	end
	s.rayParams.FilterType = Enum.RaycastFilterType.Exclude
	s.rayParams.FilterDescendantsInstances = ignored
	s.rayParams.IgnoreWater = false
end

-- 조준 레이(배율과 무관한 화면 좌표). PC = 마우스 위치, 터치 = 화면 가운데. 카메라가 없으면 nil.
local function aimRay(s: State): { Origin: Vector3, Direction: Vector3 }?
	local camera = workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local x, y
	if s.mobile then
		local viewport = camera.ViewportSize
		x, y = viewport.X / 2, viewport.Y / 2
	else
		local mouse = UserInputService:GetMouseLocation()
		x, y = mouse.X, mouse.Y
	end
	local ray = camera:ViewportPointToRay(x, y)
	return { Origin = ray.Origin, Direction = ray.Direction.Unit }
end

-- PC 마우스 조준 지면 점(수평). 아무것도 안 맞으면 nil.
local function aimGroundPoint(s: State): { x: number, z: number }?
	if s.mobile then
		return nil
	end
	local ray = aimRay(s)
	if ray == nil then
		return nil
	end
	setRayFilter(s, true)
	local result = workspace:Raycast(ray.Origin, ray.Direction * s.clientCfg.AimRayLength, s.rayParams)
	if result == nil then
		return nil
	end
	return { x = result.Position.X, z = result.Position.Z }
end

-- 설치 지점 (x, z) 의 지면(서버 PlacementProbe 와 같은 방식: 위에서 아래로 쏜다). 맞은 것이 없으면 Hit = false.
local function groundAt(
	s: State,
	x: number,
	z: number,
	rootY: number
): { Hit: boolean, Y: number?, NormalY: number?, IsWater: boolean? }
	local place = s.buildCfg.Place
	setRayFilter(s, true)
	local origin = Vector3.new(x, rootY + place.RayStartHeight, z)
	local result = workspace:Raycast(origin, Vector3.new(0, -place.RayLength, 0), s.rayParams)
	if result == nil then
		return { Hit = false }
	end
	return {
		Hit = true,
		Y = result.Position.Y,
		NormalY = result.Normal.Y,
		IsWater = result.Material == Enum.Material.Water,
	}
end

-- 수평 시선(카메라 우선, 없으면 캐릭터 정면). 길이 0 이면 BuildUiState.ghostPoint 가 (0, -1) 로 처리한다.
local function lookOf(root: BasePart): { x: number, z: number }
	local camera = workspace.CurrentCamera
	local vector = if camera ~= nil then camera.CFrame.LookVector else root.CFrame.LookVector
	return { x = vector.X, z = vector.Z }
end

-- 설치 모드 고스트를 다시 계산해서 View 에 보인다(철거 모드에서는 조준한 내 건설물에 철거 색 박스를 보인다).
local function updateDemolishMarker(s: State)
	local view = s.ghostView
	if view == nil then
		return
	end
	local ray = aimRay(s)
	if ray == nil then
		view:Hide()
		return
	end
	setRayFilter(s, false)
	local result = workspace:Raycast(ray.Origin, ray.Direction * s.clientCfg.AimRayLength, s.rayParams)
	local target: Model? = nil
	local current: Instance? = if result ~= nil then result.Instance else nil
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") and current:GetAttribute(Names.Attr.BuildId) ~= nil then
			target = current
			break
		end
		current = current.Parent
	end
	if target == nil or target:GetAttribute(Names.Attr.OwnerUserId) ~= s.player.UserId then
		view:Hide() -- 철거 표시는 내 건설물에만
		return
	end
	local cframe, size = target:GetBoundingBox()
	local ui = s.menuUi
	local color = ui.DemolishColor
	view:Show(size, cframe, { r = color[1], g = color[2], b = color[3] }, ui.GhostTransparency)
end

updateGhost = function(s: State)
	if s.destroyed then
		return
	end
	local view = s.ghostView
	if view == nil then
		return
	end
	if s.demolish then
		s.ghost = nil
		updateDemolishMarker(s)
		return
	end
	local kind = s.selected
	local root = characterRoot(s)
	if kind == nil or root == nil then
		hideGhost(s)
		return
	end
	local info = s.buildCfg.Structures[kind]
	if info == nil then
		hideGhost(s)
		return
	end
	local position = root.Position
	local point = BuildUiState.ghostPoint(
		s.buildCfg,
		{ x = position.X, y = position.Y, z = position.Z },
		lookOf(root),
		aimGroundPoint(s),
		s.mobile
	)
	local ground = groundAt(s, point.x, point.z, position.Y)
	local snapshot = s.snapshot
	local compute = BuildUiState.ghostCompute({
		Cfg = s.buildCfg,
		UiCfg = s.menuUi,
		Demolish = false,
		X = point.x,
		Z = point.z,
		Yaw = s.yaw,
		PlayerX = position.X,
		PlayerZ = position.Z,
		PlayerFootY = position.Y - s.buildCfg.Place.RootToFoot,
		Ground = ground,
		Count = if snapshot ~= nil then snapshot.Counts[kind] or 0 else 0,
		Limit = s.buildCfg.Limits.PerPlayerKind[kind],
	})
	s.ghost = { Kind = kind, X = point.x, Z = point.z, Yaw = s.yaw, Valid = compute.Valid, Code = compute.Code }

	local footprint = info.Footprint
	local groundY = if ground.Hit then ground.Y :: number else position.Y - s.buildCfg.Place.RootToFoot
	local cframe = CFrame.new(point.x, groundY + info.PivotHeight, point.z) * CFrame.Angles(0, math.rad(s.yaw), 0)
	view:Show(Vector3.new(footprint.w, footprint.h, footprint.d), cframe, compute.Color, compute.Transparency)
end

----------------------------------------------------------------------
-- 설치·철거 요청
----------------------------------------------------------------------

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 Error 로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return CODE_ERROR
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	return if accepted then CODE_OK else CODE_ERROR
end

-- 결과 메시지를 ResultClearSeconds 뒤에 지운다(그때 다시 그린다). 새 결과가 나오면 낡은 예약은 무시된다.
local function scheduleResultClear(s: State)
	s.resultToken += 1
	local token = s.resultToken
	task.delay(s.resultClearSeconds, function()
		if s.destroyed or s.resultToken ~= token then
			return
		end
		refreshMenu(s)
	end)
end

local function setResult(s: State, code: string, ok: boolean, removed: boolean)
	s.result = { Code = code, Ok = ok, At = serverNow(), Removed = removed }
	scheduleResultClear(s)
	refreshMenu(s)
end

-- 서버 요청 하나를 보내고 결과를 메시지로 올린 뒤 스냅샷을 다시 조회한다. 응답을 기다리는 동안 다시 보낼 수 없다.
local function send(s: State, removed: boolean, remote: string, ...: any)
	s.busy = true
	-- 응답: (ok: boolean, code: string, id?: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, remote, ...)
	if not called then
		Log.warn(LOG_TAG, "건설 요청 실패(%s): %s", remote, tostring(accepted))
	end
	s.busy = false
	if s.destroyed then
		return
	end
	local ok = called and accepted == true
	setResult(s, resultCode(called, accepted, code), ok, removed)
	if engaged(s) then
		fetchSnapshot(s) -- 개수·쿨다운을 곧바로 다시 보여 준다
	end
end

local function doPlace(s: State)
	updateGhost(s) -- 지금 자리로 다시 계산한다
	local ghost = s.ghost
	if ghost == nil then
		setResult(s, CODE_ERROR, false, false)
		return
	end
	if not ghost.Valid then
		-- 고스트가 빨간 자리는 서버에 보내지 않는다(편의. 서버가 어차피 다시 검증한다)
		setResult(s, GHOST_RESULT_CODES[ghost.Code] or CODE_ERROR, false, false)
		return
	end
	send(s, false, Names.Remote.BuildPlace, ghost.Kind, ghost.X, ghost.Z, ghost.Yaw)
end

-- 조준한 건설물 Model 의 Attr.BuildId 와 소유자. 못 찾으면 nil.
local function aimedBuild(s: State): (string?, any)
	local ray = aimRay(s)
	if ray == nil then
		return nil, nil
	end
	setRayFilter(s, false)
	local result = workspace:Raycast(ray.Origin, ray.Direction * s.clientCfg.AimRayLength, s.rayParams)
	local current: Instance? = if result ~= nil then result.Instance else nil
	while current ~= nil and current ~= workspace do
		if current:IsA("Model") then
			local id = current:GetAttribute(Names.Attr.BuildId)
			if Validate.string(id, s.clientCfg.MaxIdLength, 1) then
				return id :: string, current:GetAttribute(Names.Attr.OwnerUserId)
			end
		end
		current = current.Parent
	end
	return nil, nil
end

local function doRemove(s: State)
	local id, owner = aimedBuild(s)
	if id == nil then
		setResult(s, CODE_NOT_FOUND, false, true)
		return
	end
	if owner ~= s.player.UserId then
		setResult(s, CODE_NOT_OWNER, false, true) -- 남의 것은 보내지 않는다(편의. 서버가 설치자만 허용한다)
		return
	end
	send(s, true, Names.Remote.BuildRemove, id)
end

-- 설치(또는 철거 모드의 철거) 버튼·키. 건설 모드일 때만 동작한다.
local function onActionPressed(s: State)
	if s.destroyed or s.busy or not inMode(s) or not canUseBuild(s) then
		return
	end
	if s.demolish then
		doRemove(s)
	else
		doPlace(s)
	end
end

local function onRotatePressed(s: State)
	if s.destroyed or s.selected == nil or s.demolish then
		return
	end
	s.yaw = BuildUiState.rotateYaw(s.buildCfg, s.yaw)
	updateGhost(s)
end

-- 철거 모드를 켜고 끈다. 끄면 고른 종류가 있으면 설치 모드로 돌아가고, 없으면 건설 모드가 끝난다.
local function onDemolishPressed(s: State)
	if s.destroyed or not canUseBuild(s) then
		return
	end
	closeMenu(s)
	s.demolish = not s.demolish
	s.result = nil
	hideGhost(s)
	if inMode(s) then
		updateGhost(s)
	else
		s.snapshot = nil
	end
	syncHeartbeat(s)
	refreshMenu(s)
	if s.demolish and s.snapshot == nil then
		task.spawn(fetchSnapshot, s)
	end
end

local function onCancelPressed(s: State)
	if s.destroyed then
		return
	end
	exitAll(s)
end

-- 메뉴 줄의 선택: 건설 모드로 들어간다(메뉴는 닫힌다).
local function onSelectPressed(s: State, kind: any)
	if s.destroyed or not s.open or type(kind) ~= "string" or BuildKinds.Info[kind] == nil then
		return
	end
	local allowed = false
	for _, row in computeMenu(s, serverNow()).Rows do
		if row.Kind == kind then
			allowed = row.CanSelect -- 상한에 찬 종류는 고르지 않는다(편의. 서버가 어차피 다시 검증한다)
			break
		end
	end
	if not allowed then
		return
	end
	s.selected = kind
	s.demolish = false
	s.result = nil
	closeMenu(s)
	updateGhost(s)
	syncHeartbeat(s)
	refreshMenu(s)
end

local function onClosePressed(s: State)
	if s.destroyed then
		return
	end
	closeMenu(s)
	if not inMode(s) then
		s.snapshot = nil
	end
	syncHeartbeat(s)
	refreshMenu(s)
end

-- PC 키: F = 건설 모드가 아니면 메뉴 열기/닫기, 건설 모드면 끝내기 · C = 설치(철거 모드에서는 철거) · T = 회전 · Y = 철거 모드 토글.
-- 처리된 입력(채팅·메뉴)·글자 입력 중이면 무시하고, 열기 버튼이 보일 때(민간인·살아 있음)만 동작한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	local keyCode = input.KeyCode
	if
		keyCode ~= s.keys.Open
		and keyCode ~= s.keys.Place
		and keyCode ~= s.keys.Rotate
		and keyCode ~= s.keys.Demolish
	then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then
		return
	end
	if keyCode == s.keys.Open then
		if inMode(s) then
			exitAll(s)
		elseif s.open then
			onClosePressed(s)
		else
			openMenu(s)
		end
	elseif keyCode == s.keys.Place then
		onActionPressed(s)
	elseif keyCode == s.keys.Rotate then
		onRotatePressed(s)
	elseif keyCode == s.keys.Demolish then
		onDemolishPressed(s)
	end
end

----------------------------------------------------------------------
-- 토스트·소리
----------------------------------------------------------------------

-- 토스트 목록 → ViewModel → View. 만료된 토스트를 목록에서 지운다.
refreshToasts = function(s: State)
	if s.destroyed then
		return
	end
	local now = serverNow()
	local kept: { Toast } = {}
	for _, toast in s.toasts do
		if toast.At > now then
			toast.At = now -- 시계가 조금 뒤로 갔다: 나이가 음수가 되어 사라지지 않게 맞춘다
		end
		if now - toast.At < s.toastSeconds then
			table.insert(kept, toast)
		end
	end
	s.toasts = kept

	local rects: { Rect } = {}
	local shown: { Rect } = {}
	local view = s.toastView
	if view ~= nil then
		local viewModel = BuildUiState.toastCompute({
			Toasts = s.toasts,
			Now = now,
			CfgClient = s.clientCfg,
			UiCfg = s.toastUi,
		})
		local screen = view:LogicalScreen()
		if screen ~= nil then
			-- 건설 열기 버튼(차고 열기 버튼 바로 아래) 아래부터 쌓는다. 기본 자리에 줄이 모자라면(모바일 가로·좁은 화면) 빈자리로 옮긴다: 지금 상태(살아 있음·앉음·건설 모드 막대)에서 보이는
			-- 모든 HUD 를 피한다(HudLayout.toastRows — 장면 점검과 같은 계산). 경보가 우선이다: 파밍 토스트가 이 줄을 피하고 이 줄은 파밍 토스트를 피하지 않는다.
			local menuView = s.menuView
			local barVisible = false
			if menuView ~= nil then
				barVisible = next(menuView:GetBarRects()) ~= nil
			end
			rects = HudLayout.toastRows(
				hudContext(s),
				"BuildToast",
				screen,
				s.mobile,
				uiScaleOf(s, s.mobile),
				liveHudState(s.player, barVisible),
				#viewModel.Rows,
				s.maxVisible,
				nil
			)
		end
		view:Render(viewModel, rects)
		for index = 1, math.min(#viewModel.Rows, #rects) do
			table.insert(shown, rects[index]) -- 실제로 그려진 줄만(자리가 모자라면 아랫줄은 그리지 않는다)
		end
	end
	s.toastRects = shown
	syncHeartbeat(s)
end

-- 알림 소리: Sounds[종류].SoundId 가 비어 있으면 소리 없이 시각 알림만(Instance 도 만들지 않는다). 재생 실패가 토스트를 막지 않게 pcall 로 감싼다.
local function playAlarmSound(s: State, kind: string)
	local sounds: any = s.buildCfg.Alarm.Sounds
	local soundKey = if kind == Names.BuildKind.Tripwire then "Laser" else kind
	local entry: any = if type(sounds) == "table" then sounds[soundKey] else nil
	if type(entry) ~= "table" or not Validate.string(entry.SoundId, nil, 1) then
		return
	end
	local playerGui = s.player:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = "BuildAlarmSound"
	local soundId: string = entry.SoundId
	sound.SoundId = if string.match(soundId, "^%d+$") then "rbxassetid://" .. soundId else soundId
	if Validate.number(entry.Volume, 0) then
		sound.Volume = entry.Volume
	end
	sound.Parent = playerGui
	-- 재생 실패(잘못된 에셋 ID 등)는 시각 알림에 영향이 없어야 하므로 조용히 넘긴다
	pcall(function()
		sound.Ended:Connect(function()
			sound:Destroy() -- 재생이 끝나면 치운다
		end)
		sound:Play()
	end)
	-- 잘못된 ID·로딩 실패면 Ended 가 오지 않으므로 상한 시간 뒤 어떤 경우에도 치운다(이미 치웠으면 건너뛴다)
	task.delay(s.soundMaxSeconds, function()
		if sound.Parent ~= nil then
			sound:Destroy()
		end
	end)
end

-- Build.Alarm 하나를 처리한다. 형식이 틀리면 무시한다. 올렸으면 true.
local function handleAlarm(s: State, raw: any): boolean
	if s.destroyed then
		return false
	end
	local alarm = BuildUiState.parseAlarm(s.clientCfg, BuildKinds, raw)
	if alarm == nil then
		return false
	end
	-- 알림을 받은 순간의 내 위치 기준 방향·거리(루트가 없으면 카메라)
	local fromX, fromZ = 0, 0
	local root = characterRoot(s)
	if root ~= nil then
		fromX, fromZ = root.Position.X, root.Position.Z
	else
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			fromX, fromZ = camera.CFrame.Position.X, camera.CFrame.Position.Z
		end
	end
	s.nextToastKey += 1
	table.insert(s.toasts, {
		Key = alarm.DeviceId .. "#" .. tostring(s.nextToastKey),
		Text = BuildUiState.alarmMessage(s.config.Strings, alarm, fromX, fromZ),
		At = serverNow(),
	})
	while #s.toasts > s.maxVisible do
		table.remove(s.toasts, 1) -- 동시에 보이는 수를 넘으면 가장 오래된 것부터 지운다
	end
	refreshToasts(s)
	playAlarmSound(s, alarm.Kind)
	return true
end

----------------------------------------------------------------------
-- Heartbeat 연결 (메뉴 창·건설 모드·토스트 중 하나라도 있는 동안만 하나)
----------------------------------------------------------------------

local function stopHeartbeat(s: State)
	local connection = s.heartbeat
	if connection ~= nil then
		s.heartbeat = nil
		connection:Disconnect()
	end
end

local function onHeartbeat(s: State, dt: number)
	if s.destroyed then
		stopHeartbeat(s)
		return
	end
	if #s.toasts > 0 then
		refreshToasts(s) -- 페이드·만료(끝나면 연결을 맞춘다)
	end
	if not engaged(s) then
		return
	end
	-- 건설 모드: GhostSnapSeconds 마다 고스트를 다시 계산한다
	if inMode(s) then
		s.ghostAccumulator += dt
		if s.ghostAccumulator >= s.ghostSeconds then
			s.ghostAccumulator = 0
			updateGhost(s)
		end
	end
	-- SnapshotPollSeconds 마다 다시 조회한다(이전 조회가 끝나기 전에는 쌓지 않는다)
	s.pollAccumulator += dt
	if s.pollAccumulator >= s.pollSeconds and not s.fetching then
		s.pollAccumulator = 0
		s.fetching = true
		task.spawn(function()
			fetchSnapshot(s)
			s.fetching = false
		end)
	end
end

syncHeartbeat = function(s: State)
	if s.destroyed or not (engaged(s) or #s.toasts > 0) then
		stopHeartbeat(s)
		return
	end
	if s.heartbeat == nil then
		s.heartbeat = RunService.Heartbeat:Connect(function(dt: number)
			onHeartbeat(s, dt)
		end)
	end
end

----------------------------------------------------------------------
-- 화면 크기
----------------------------------------------------------------------

-- 화면 크기·터치 여부를 View 둘에 알린다(실제 px. 배율로 나누는 것은 View 가 한다).
local function applyLayout(s: State)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local size = camera.ViewportSize
	local screen = { w = size.X, h = size.Y }
	s.mobile = isMobile()
	local menu = s.menuView
	if menu ~= nil then
		menu:SetLayout(screen, s.mobile)
	end
	local toast = s.toastView
	if toast ~= nil then
		toast:SetLayout(screen, s.mobile)
	end
	requestRefresh(s)
end

-- 현재 카메라의 화면 크기 변경을 지켜본다(카메라가 바뀌면 다시 연결).
local function watchCamera(s: State)
	local previous = s.cameraConnection
	if previous ~= nil then
		previous:Disconnect()
		s.cameraConnection = nil
	end
	local camera = workspace.CurrentCamera
	if camera ~= nil then
		s.cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			applyLayout(s)
		end)
	end
	applyLayout(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 셋을 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local toast = BuildToastView.new({ Parent = playerGui, Config = s.config })
	s.toastView = toast
	s.janitor:Add(toast)

	local ghost = BuildGhostView.new({ Parent = workspace })
	s.ghostView = ghost
	s.janitor:Add(ghost)

	local menu = BuildMenuView.new({ Parent = playerGui, Config = s.config })
	s.menuView = menu
	s.janitor:Add(menu)
	s.janitor:Add(menu.OpenPressed:Connect(function()
		openMenu(s)
	end))
	s.janitor:Add(menu.ClosePressed:Connect(function()
		onClosePressed(s)
	end))
	s.janitor:Add(menu.SelectPressed:Connect(function(kind: any)
		onSelectPressed(s, kind)
	end))
	s.janitor:Add(menu.RotatePressed:Connect(function()
		onRotatePressed(s)
	end))
	s.janitor:Add(menu.PlacePressed:Connect(function()
		onActionPressed(s)
	end))
	s.janitor:Add(menu.DemolishPressed:Connect(function()
		onDemolishPressed(s)
	end))
	s.janitor:Add(menu.CancelPressed:Connect(function()
		onCancelPressed(s)
	end))

	watchCamera(s)
	refreshMenu(s) -- 접속 직후: 진영을 고르기 전에는 열기 버튼이 보이지 않는다
	refreshToasts(s)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	stopHeartbeat(s)
	local connection = s.cameraConnection
	if connection ~= nil then
		s.cameraConnection = nil
		connection:Disconnect()
	end
	s.janitor:Cleanup()
	s.menuView = nil
	s.toastView = nil
	s.ghostView = nil
end

local BuildController = {
	Name = "BuildController",
	Priority = 79,
}

function BuildController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "BuildController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local buildCfg: any = config.Build
	local uiAll: any = config.Ui
	assert(
		type(buildCfg) == "table" and type(buildCfg.Client) == "table",
		"BuildController: Config.Build.Client 가 없다"
	)
	assert(
		type(uiAll) == "table" and type(uiAll.BuildMenu) == "table" and type(uiAll.BuildToast) == "table",
		"BuildController: Config.Ui.BuildMenu·BuildToast 가 없다"
	)
	local client: any = buildCfg.Client
	local openKey, openName = keyOf(client, "OpenKey")
	local placeKey, placeName = keyOf(client, "PlaceKey")
	local rotateKey, rotateName = keyOf(client, "RotateKey")
	local demolishKey, demolishName = keyOf(client, "DemolishKey")

	local s: State = {
		player = player,
		hudCtx = nil,
		janitor = Janitor.new(),
		controllers = ctx.Controllers or {},
		config = config,
		buildCfg = buildCfg,
		clientCfg = client,
		menuUi = uiAll.BuildMenu,
		toastUi = uiAll.BuildToast,
		keys = { Open = openKey, Place = placeKey, Rotate = rotateKey, Demolish = demolishKey },
		keyNames = { Open = openName, Place = placeName, Rotate = rotateName, Demolish = demolishName },
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Build.Client"),
		pollSeconds = requiredSetting(client, "SnapshotPollSeconds", "Config.Build.Client"),
		resultClearSeconds = requiredSetting(client, "ResultClearSeconds", "Config.Build.Client"),
		toastSeconds = requiredSetting(client, "ToastSeconds", "Config.Build.Client"),
		maxVisible = math.max(1, math.floor(requiredSetting(client, "MaxVisible", "Config.Build.Client"))),
		ghostSeconds = requiredSetting(client, "GhostSnapSeconds", "Config.Build.Client"),
		soundMaxSeconds = requiredSetting(buildCfg.Alarm, "SoundMaxSeconds", "Config.Build.Alarm"),
		menuView = nil,
		toastView = nil,
		ghostView = nil,
		toasts = {},
		toastRects = {},
		nextToastKey = 0,
		snapshot = nil,
		lastSeq = nil,
		result = nil,
		resultToken = 0,
		open = false,
		selected = nil,
		demolish = false,
		yaw = 0,
		ghost = nil,
		busy = false,
		fetching = false,
		pollAccumulator = 0,
		ghostAccumulator = 0,
		mobile = isMobile(),
		heartbeat = nil,
		refreshQueued = false,
		cameraConnection = nil,
		rayParams = RaycastParams.new(),
		destroyed = false,
	}
	state = s

	-- 입력(PC 키). 열기 버튼·막대 버튼·메뉴 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))

	-- 내 진영·스폰 단계가 바뀔 때만 메뉴를 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	s.janitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(s)
	end))
	s.janitor:Add(player.Destroying:Connect(function()
		teardown(s)
	end))

	-- Init 은 대기 금지: PlayerGui 가 이미 있으면 지금 만들고, 없으면 Start 에서 기다려서 만든다.
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui ~= nil then
		setupViews(s, playerGui)
	end
end

-- 서버 이벤트 구독(별도 스레드: Net.* 는 서버가 리모트를 만들 때까지 기다릴 수 있다)
local function subscribe(s: State, remote: string, handler: (State, any) -> any)
	local ok, connection = pcall(Net.onClientEvent, remote, function(payload: any)
		handler(s, payload)
	end)
	if not ok then
		Log.error(LOG_TAG, "%s 를 구독하지 못했다: %s", remote, tostring(connection))
		return
	end
	if s.destroyed then
		connection:Disconnect()
		return
	end
	s.janitor:Add(connection)
end

function BuildController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	task.spawn(subscribe, s, Names.Remote.BuildAlarm, handleAlarm)

	if s.destroyed or s.menuView ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 건설 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupViews(s, playerGui)
end

-- 지금 보이는 경보 토스트 줄의 자리(배율 적용 전 px, 위에서부터). 복사본. FarmController 가 파밍 토스트의 Avoid 에 더한다.
-- 건설 모드 막대가 보이는가(FarmController 가 파밍 토스트가 피할 HUD 를 정하려고 읽는다).
function BuildController.isBarVisible(): boolean
	local s = state
	local menuView = if s ~= nil then s.menuView else nil
	return menuView ~= nil and next(menuView:GetBarRects()) ~= nil
end

function BuildController.getToastRects(): { Rect }
	local s = state
	local copy: { Rect } = {}
	if s == nil or s.destroyed then
		return copy
	end
	for _, rect in s.toastRects do
		table.insert(copy, { x = rect.x, y = rect.y, w = rect.w, h = rect.h })
	end
	return copy
end

-- 건설 창과 건설 모드(막대)를 모두 닫는다. 차고 창이 열릴 때 FarmController 가 부른다(같은 층의 모달이 겹치지 않게). 닫을 것이 없으면 아무것도 하지 않는다.
-- D-403: 건설 알림 줄에 한 줄을 더한다(정제소 알림 — RefineryController 가 부른다). 경보 토스트와 같은 줄·같은 수명을 쓴다.
function BuildController.addNotice(text: any)
	local s = state
	if s == nil or s.destroyed or type(text) ~= "string" or text == "" then
		return
	end
	s.nextToastKey += 1
	table.insert(s.toasts, { Key = "notice#" .. tostring(s.nextToastKey), Text = text, At = serverNow() })
	while #s.toasts > s.maxVisible do
		table.remove(s.toasts, 1)
	end
	refreshToasts(s)
end

function BuildController.closeAll()
	local s = state
	if s == nil or s.destroyed then
		return
	end
	if s.open or inMode(s) then
		exitAll(s)
	end
end

-- 시험·점검용 읽기 전용 접근
function BuildController.getMenuView(): BuildMenuView.View?
	local s = state
	return if s ~= nil then s.menuView else nil
end

function BuildController.getToastView(): BuildToastView.View?
	local s = state
	return if s ~= nil then s.toastView else nil
end

function BuildController.getGhostView(): BuildGhostView.View?
	local s = state
	return if s ~= nil then s.ghostView else nil
end

function BuildController.getState(): {
	Open: boolean,
	Selected: string?,
	Demolish: boolean,
	Yaw: number,
	Ticking: boolean,
	Busy: boolean,
	LastSeq: number?,
	ToastCount: number,
	Ghost: GhostState?,
}?
	local s = state
	if s == nil then
		return nil
	end
	return {
		Open = s.open,
		Selected = s.selected,
		Demolish = s.demolish,
		Yaw = s.yaw,
		Ticking = s.heartbeat ~= nil,
		Busy = s.busy,
		LastSeq = s.lastSeq,
		ToastCount = #s.toasts,
		Ghost = s.ghost,
	}
end

return BuildController
