--!strict
-- [Roblox · 클라이언트] 민간인 파밍 토스트·차고 창 컨트롤러 (Priority 78, DebrisController 77 뒤). 계약: docs/stages/stage-10a.md §3.8·§6·§7, 결정 D-254·D-255.
-- 사양: "맵의 집에서 파밍한 것은 잃으면(사망, 진영 전환, 차량 파괴) 사라진다. 포인트로 해금한 것은 언제든 다시 꺼내 쓸 수 있다." "서버 권한: 소환은 서버에서만 확정한다." "PC 와 모바일 모두 지원."
-- 하는 일: (1) 서버의 Farm.Result 를 받아 형식을 검증하고(FarmUiState.parseResult) 토스트로 올린다(획득·이미 비어 있음·거절).
--          (2) 민간인(살아 있을 때)에게만 위쪽 가운데 '차고' 열기 버튼(PC 는 G 키 — 군인의 '차량 소환' 버튼과 같은 자리)을 보이고, 차고 창을 열면 서버의 Farm.GetState 스냅샷(내 파밍 차량 권리·부품·소환 쿨다운·현재 꺼낸 차량)을
--              열 때와 SnapshotPollSeconds 마다 조회해서 차량 줄마다 상태를 보여 준다. 줄의 '꺼내기' 를 누르면 기존 Vehicle.Summon(차량 ID 문자열 하나)을 보내고 (ok, code) 결과를 메시지로 보인 뒤 스냅샷을 다시 조회한다.
--          (3) 서버가 장부 변화(획득·소모·정리)를 Farm.State 로 밀어 주면 Seq 순서·형식을 검증해 채택하고 창이 열려 있으면 다시 그린다.
-- 하지 않는 일: 파밍·소환 가능 여부·해금·쿨다운의 최종 판정(서버 FarmService·VehicleService 가 전부 다시 검증한다. 줄 상태·비활성 버튼은 표시·편의일 뿐이다), 표시 규칙(Logic/FarmUiState),
--          화면 구성(Ui/FarmToastView·FarmGarageView). 파밍 지점 상호작용은 리모트가 아니라 서버 ProximityPrompt 다(클라이언트는 아무것도 보내지 않는다).
-- 공개 함수: closeWindow()(차고 창 닫기 — BuildController 가 건설 창을 열 때 부른다. 차고 창을 열 때는 반대로 BuildController.closeAll() 을 부른다. 새로 여는 쪽이 이긴다). 그 밖에는 시험용 getToastView·getGarageView·getState 만.
--
-- (10b 추가 — 동작 보존. 계약: docs/stages/stage-10b.md §3.9, 결정 D-276·D-278) 차고 창에 탭 둘(차고 | 개조)이 생겼다. 개조 탭이 열리면 열릴 때와 Config.Mod.Client.SnapshotPollSeconds 마다
--   Net.invokeServer(Mod.GetState)를 조회하고(pcall, ModUiState.parseSnapshot·acceptSnapshot 통과분만 채택), 줄의 '설치' → Net.invokeServer(Mod.Install, 대상 차량, 개조 ID, 무기 상품 ID?)(pcall, (ok, code) → 결과 메시지)
--   뒤 곧바로 두 스냅샷(Mod·Farm: 부품 소모)을 다시 조회한다. 무기 거치 줄은 무기 선택 줄에서 고른 무기 상품 ID 를 option 으로 보낸다. 서버가 대상·거리·소유·탑승·부품을 전부 다시 검증한다(표시·비활성 버튼은 편의).
--   파밍 토스트의 앵커는 건설 열기 버튼 영역이다(차고 열기 버튼 아래에 건설 버튼이 놓인다). 차고·건설 열기 버튼과 BuildController 의 경보 줄(getToastRects)은 Avoid 에 더한다(경보가 우선). 새 프롬프트·키는 없다.
--
-- 수명주기: Init 에서 View·입력·Attribute 구독·정리를 연결한다(대기 금지, 서버 통신 없음). PlayerGui 가 아직 없으면 Start 가 기다려서 View 를 만든다.
--          Net.onClientEvent 는 서버가 리모트를 만들 때까지 기다리므로 Init 이 아니라 Start 에서 별도 스레드로 연결한다(BaseController 와 같다. profile_write_window 가 Init 의 대기를 잡는다).
-- 갱신: 이벤트가 있을 때만(task.defer 로 같은 프레임의 변경을 한 번에). Heartbeat 연결은 "차고 창이 열려 있거나 토스트가 하나 이상 있는 동안만" 하나(토스트 페이드·만료, 창이 열린 동안의 조회 누적기, 쿨다운 글자)이고 둘 다 없으면 끊는다.
-- 시계: 토스트 나이·쿨다운 남은 시간은 workspace:GetServerTimeNow() 로 잰다(계약은 토스트 At 이 os.clock 이었으나 Lune 시험의 가짜 시계로 결정적으로 시험할 수 있게 서버 시각을 쓴다. 나이(차이)만 쓰므로 결과는 같다. BaseController 와 같은 결정).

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
local Net = require(Shared:WaitForChild("Net"))
local BaseUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BaseUiState"))
local BuildUiState = require(Shared:WaitForChild("Logic"):WaitForChild("BuildUiState"))
local FarmLoot = require(Shared:WaitForChild("Logic"):WaitForChild("FarmLoot"))
local FarmUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FarmUiState"))
local MapLoadingState = require(Shared:WaitForChild("Logic"):WaitForChild("MapLoadingState"))
local ModUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ModUiState"))
local SpawnFlow = require(Shared:WaitForChild("Logic"):WaitForChild("SpawnFlow"))
local VehicleUiState = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleUiState"))
local CivilianUnlocks = require(Shared:WaitForChild("Data"):WaitForChild("Unlocks"):WaitForChild("Civilian"))
local ModsData = require(Shared:WaitForChild("Data"):WaitForChild("Mods"))
local WeaponsData = require(Shared:WaitForChild("EquipmentData")).Rifles
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local FarmGarageView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("FarmGarageView"))
local FarmToastView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("FarmToastView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type Toast = { Key: string, Result: FarmUiState.Result, At: number }

type State = {
	player: Player,
	hudCtx: any?, -- HudLayout 문맥(처음 쓸 때 만든다)
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모은다
	config: any, -- 집계 Config
	clientCfg: any, -- Config.Farm.Client
	modCfg: any, -- Config.Mod
	modClient: any, -- Config.Mod.Client
	toastUi: any, -- Config.Ui.FarmToast
	data: any, -- DataController (getProfile 만 쓴다. 없으면 nil = 해금을 모른다)
	controllers: { [string]: any }, -- 다른 컨트롤러(BuildController.getToastRects 만 읽는다. 없을 수 있다)
	modOrder: { string }, -- 차고 창 부품 줄 순서(획득 표의 Mod 항목, FarmLoot.entries 순서)
	weaponOrder: { string }, -- 개조 탭 무기 선택 줄 순서(Config.Mod.WeaponMount.Allowed 의 키를 Data/Weapons.List 순으로)
	openKey: EnumItem, -- PC 차고 키(Config.Farm.Client.OpenKey)
	waitTimeout: number,
	pollSeconds: number,
	resultClearSeconds: number,
	toastSeconds: number,
	maxVisible: number,
	toastView: FarmToastView.View?,
	garageView: FarmGarageView.View?,
	toasts: { Toast }, -- 오래된 것이 앞
	nextToastKey: number, -- 토스트 Key 용 단조 증가 번호
	snapshot: FarmUiState.Snapshot?, -- 채택한 가장 새로운 서버 스냅샷(창이 닫히면 비운다)
	lastSeq: number?, -- 채택한 가장 큰 Seq(낡은 스냅샷을 버리는 기준)
	tab: string, -- 지금 탭("Garage" | "Mods")
	modSnapshot: ModUiState.Snapshot?, -- 채택한 가장 새로운 Mod.GetState 스냅샷(창이 닫히거나 차고 탭으로 돌아가면 비운다)
	modLastSeq: number?,
	modResult: { Code: string, At: number }?, -- 마지막 설치 요청 결과(받은 서버 시각)
	modResultToken: number,
	selectedOption: string?, -- 무기 거치에서 고른 무기 상품 ID
	modBusy: boolean, -- 설치 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	modFetching: boolean, -- 개조 탭 주기 조회가 서버 응답을 기다리는 중
	modPollAccumulator: number,
	result: { Code: string, At: number }?, -- 마지막 소환 요청 결과(받은 서버 시각)
	resultToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	open: boolean, -- 차고 창이 열려 있다
	busy: boolean, -- 소환 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	fetching: boolean, -- 주기 조회가 서버 응답을 기다리는 중(조회가 쌓이지 않게)
	pollAccumulator: number, -- 마지막 주기 조회 뒤 흐른 시간
	cooldownShown: boolean, -- 마지막으로 그린 줄 상태에 쿨다운이 있었다(끝나는 프레임에 한 번 더 그리려고)
	mobile: boolean, -- 터치 UI 판정
	heartbeat: RBXScriptConnection?, -- 창이 열려 있거나 토스트가 있는 동안만 연결
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	cameraConnection: RBXScriptConnection?, -- 현재 카메라의 화면 크기 변경 연결
	destroyed: boolean,
}

local LOG_TAG = "Farm"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 결과 코드. Config.Strings.Farm.Garage.Results.Error 와 같은 이름.
local CODE_ERROR = "Error"
local CODE_OK = "Ok"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- Config 수치 읽기(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(section: any, key: string, where: string): number
	local value = if type(section) == "table" then section[key] else nil
	assert(
		Validate.number(value, 0),
		"FarmController: " .. where .. "." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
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

----------------------------------------------------------------------
-- 토스트
----------------------------------------------------------------------

local refreshToasts: (s: State) -> () -- 아래에서 정의(Heartbeat 연결이 부른다)
local syncHeartbeat: (s: State) -> ()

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

	local view = s.toastView
	if view ~= nil then
		local viewModel = FarmUiState.toastCompute({
			Toasts = s.toasts,
			Now = now,
			CfgClient = s.clientCfg,
			UiCfg = s.toastUi,
			Strings = s.config.Strings,
		})
		local rects: { BaseUiState.Rect } = {}
		local screen = view:LogicalScreen()
		if screen ~= nil then
			-- 건설 열기 버튼(차고 열기 버튼 = 군인 '차량 소환' 버튼 자리 바로 아래) 아래부터 쌓는다. 기본 자리에 줄이 모자라면(모바일 가로·좁은 화면) 빈자리로 옮긴다: 지금 상태(살아 있음·앉음·
			-- 건설 모드 막대)에서 보이는 모든 HUD 를 피한다(HudLayout.toastRows — 장면 점검과 같은 계산). BuildController 의 경보 줄도 피한다(경보가 우선: 경보 줄은 파밍 줄을 피하지 않는다).
			local build: any = s.controllers.BuildController
			local extra: { BaseUiState.Rect } = {}
			local barVisible = false
			if type(build) == "table" then
				if type(build.getToastRects) == "function" then
					for _, rect in build.getToastRects() do
						table.insert(extra, rect)
					end
				end
				if type(build.isBarVisible) == "function" then
					barVisible = build.isBarVisible() == true
				end
			end
			rects = HudLayout.toastRows(
				hudContext(s),
				"FarmToast",
				screen,
				s.mobile,
				uiScaleOf(s, s.mobile),
				liveHudState(s.player, barVisible),
				#viewModel.Rows,
				s.maxVisible,
				extra
			)
		end
		view:Render(viewModel, rects)
	end
	syncHeartbeat(s)
end

----------------------------------------------------------------------
-- 차고 창
----------------------------------------------------------------------

-- 지금 차고 창 상태(FarmUiState.garageCompute). 서버 값(진영·스폰 단계·스냅샷·해금 표)과 로컬 값(마지막 결과)으로 계산한다.
local function computeGarage(s: State, now: number): FarmUiState.GarageViewModel
	local profile: any = if s.data ~= nil then s.data.getProfile() else nil
	local unlocked: any = if type(profile) == "table" then profile.Unlocked else nil
	return FarmUiState.garageCompute({
		Faction = readString(s.player, Names.Attr.Faction),
		CivilianFaction = Names.Faction.Civilian,
		Phase = readString(s.player, Names.Attr.SpawnPhase),
		AlivePhase = SpawnFlow.Phase.Alive,
		Registry = VehiclesData,
		Strings = s.config.Strings,
		Unlocked = if type(unlocked) == "table" then unlocked else nil,
		ModOrder = s.modOrder,
		Snapshot = s.snapshot,
		Now = now,
		Result = s.result,
		ResultClearSeconds = s.resultClearSeconds,
	})
end

-- 지금 개조 탭 상태(ModUiState.tabCompute). 서버 값(Mod·Farm 스냅샷·해금 표)과 로컬 값(선택한 무기·마지막 결과)으로 계산한다.
local function computeMods(s: State, now: number): ModUiState.TabViewModel
	local profile: any = if s.data ~= nil then s.data.getProfile() else nil
	local unlocked: any = if type(profile) == "table" then profile.Unlocked else nil
	local farm = s.snapshot
	return ModUiState.tabCompute({
		Snapshot = s.modSnapshot,
		Registry = ModsData,
		Cfg = s.modCfg,
		Strings = s.config.Strings,
		FarmMods = if farm ~= nil then farm.Mods else nil,
		Unlocked = if type(unlocked) == "table" then unlocked else nil,
		Now = now,
		Result = s.modResult,
		ResultClearSeconds = s.modClient.ResultClearSeconds,
		SelectedOption = s.selectedOption,
		WeaponItemOrder = s.weaponOrder,
	})
end

-- 창을 닫는다(진영·단계 변경으로 열기 버튼이 사라졌을 때도). 낡은 스냅샷을 비운다(폴링은 Heartbeat 연결이 열린 동안만이라 연결을 맞춘다). 탭은 차고로 되돌린다.
local function closeWindow(s: State)
	s.open = false
	s.snapshot = nil
	s.tab = "Garage"
	s.modSnapshot = nil
	s.modResult = nil
	s.cooldownShown = false
	local view = s.garageView
	if view ~= nil then
		view:SetOpen(false)
		view:SetTab("Garage")
	end
	syncHeartbeat(s)
end

-- 서버 값 + 로컬 상태로 차고 창 상태를 계산해서 View 에 반영한다.
local function refreshGarage(s: State)
	local view = s.garageView
	if view == nil or s.destroyed then
		return
	end
	local viewModel = computeGarage(s, serverNow())
	if s.open and not viewModel.ButtonVisible then
		closeWindow(s) -- 민간인이 아니게 되었거나 죽었다: 열린 창도 닫는다
	end
	view:Render(viewModel)
	if s.open and s.tab == "Mods" then
		view:RenderMods(computeMods(s, serverNow()))
	end
end

-- 새로 받은 스냅샷(조회 응답·Farm.State 푸시)을 형식·Seq 규칙으로 채택한다. 형식이 틀리거나 낡은 값, 창이 닫힌 뒤의 값은 무시한다. 채택했으면 true.
local function adoptSnapshot(s: State, raw: any): boolean
	if s.destroyed or not s.open then
		return false
	end
	local snapshot = FarmUiState.parseSnapshot(s.clientCfg, raw)
	if snapshot == nil or not FarmUiState.acceptSnapshot(s.lastSeq, snapshot.Seq) then
		return false
	end
	s.lastSeq = snapshot.Seq
	s.snapshot = snapshot
	return true
end

-- 스냅샷을 한 번 조회해서 채택한다(서버 호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 창이 열린 동안에만 쓴다. 대기(yield)하므로 별도 스레드에서 부른다.
local function fetchSnapshot(s: State)
	local ok, result = pcall(Net.invokeServer, Names.Remote.FarmGetState)
	if not ok then
		Log.warn(LOG_TAG, "차고 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptSnapshot(s, result) then
		refreshGarage(s)
	end
end

-- 개조 탭 스냅샷(Mod.GetState 응답)을 형식·Seq 규칙으로 채택한다. 형식이 틀리거나 낡은 값, 개조 탭이 아닐 때의 값은 무시한다. 채택했으면 true.
local function adoptModSnapshot(s: State, raw: any): boolean
	if s.destroyed or not s.open or s.tab ~= "Mods" then
		return false
	end
	local snapshot = ModUiState.parseSnapshot(s.modClient, ModsData, raw, function(value: any): boolean
		return typeof(value) == "Instance" and (value :: Instance):IsA("Model")
	end)
	if snapshot == nil or not ModUiState.acceptSnapshot(s.modLastSeq, snapshot.Seq) then
		return false
	end
	s.modLastSeq = snapshot.Seq
	s.modSnapshot = snapshot
	return true
end

-- 개조 스냅샷을 한 번 조회해서 채택한다(호출 제한·통신 오류·nil 응답은 조용히 넘긴다 — 다음 폴링이 다시 묻는다). 대기(yield)하므로 별도 스레드에서 부른다.
local function fetchModSnapshot(s: State)
	local ok, result = pcall(Net.invokeServer, Names.Remote.ModGetState)
	if not ok then
		Log.warn(LOG_TAG, "개조 상태를 조회하지 못했다: %s", tostring(result))
		return
	end
	if adoptModSnapshot(s, result) then
		refreshGarage(s)
	end
end

local function openWindow(s: State)
	local view = s.garageView
	if view == nil or s.destroyed or s.open then
		return
	end
	if not computeGarage(s, serverNow()).ButtonVisible then
		return -- 민간인이 아니거나 죽었다
	end
	-- 건설 창과 같은 층(DisplayOrder)의 가운데 모달이라 한 번에 하나만 연다: 새로 여는 쪽이 이긴다(건설 창·건설 모드를 닫는다)
	local build: any = s.controllers.BuildController
	if type(build) == "table" and type(build.closeAll) == "function" then
		build.closeAll()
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
	refreshGarage(s)
	syncHeartbeat(s)
	task.spawn(fetchSnapshot, s) -- 열자마자 한 번 조회한다
end

-- 같은 프레임에 여러 번 일어난 변경(Attribute 여러 개·프로필 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refreshGarage(s)
		refreshToasts(s)
	end)
end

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
		refreshGarage(s)
	end)
end

-- 줄의 꺼내기 버튼: 서버에 차량 ID 문자열 하나만 보낸다(진영·해금·파밍 권리·쿨다운·자리는 서버가 읽는다). 응답을 기다리는 동안 다시 누를 수 없다.
local function onSummonPressed(s: State, vehicleId: any)
	if s.destroyed or s.busy or not s.open or type(vehicleId) ~= "string" then
		return
	end
	local allowed = false
	for _, row in computeGarage(s, serverNow()).Rows do
		if row.VehicleId == vehicleId then
			allowed = row.CanSummon -- 누를 수 없는 줄은 보내지 않는다(편의. 서버가 어차피 다시 검증한다)
			break
		end
	end
	if not allowed then
		return
	end
	s.busy = true

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, Names.Remote.VehicleSummon, vehicleId, "Nearby")
	if not called then
		Log.warn(LOG_TAG, "차량 꺼내기 요청 실패: %s", tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	s.result = { Code = resultCode(called, accepted, code), At = serverNow() }
	scheduleResultClear(s)
	refreshGarage(s)
	if s.open then
		fetchSnapshot(s) -- 소환 결과(쿨다운·현재 차량·권리 소모)를 곧바로 다시 보여 준다
	end
end

-- 개조 결과 메시지를 Mod.Client.ResultClearSeconds 뒤에 지운다(그때 다시 그린다). 새 결과가 나오면 낡은 예약은 무시된다.
local function scheduleModResultClear(s: State)
	s.modResultToken += 1
	local token = s.modResultToken
	task.delay(s.modClient.ResultClearSeconds, function()
		if s.destroyed or s.modResultToken ~= token then
			return
		end
		refreshGarage(s)
	end)
end

-- 줄의 설치 버튼: 서버에 (대상 차량, 개조 ID, 무기 상품 ID?)만 보낸다(진영·거리·소유·탑승·부품·무기 보유는 서버가 읽는다). 응답을 기다리는 동안 다시 누를 수 없다.
local function onInstallPressed(s: State, modId: any)
	if s.destroyed or s.modBusy or not s.open or s.tab ~= "Mods" or type(modId) ~= "string" then
		return
	end
	local snapshot = s.modSnapshot
	if snapshot == nil or snapshot.Target == nil then
		return
	end
	local row = nil
	for _, candidate in computeMods(s, serverNow()).Rows do
		if candidate.ModId == modId then
			row = candidate
			break
		end
	end
	if row == nil or not row.CanInstall then
		return -- 누를 수 없는 줄은 보내지 않는다(편의. 서버가 어차피 다시 검증한다)
	end
	s.modBusy = true

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local option: string? = if row.NeedsOption then s.selectedOption else nil
	local called, accepted, code = pcall(Net.invokeServer, Names.Remote.ModInstall, snapshot.Target, modId, option)
	if not called then
		Log.warn(LOG_TAG, "개조 설치 요청 실패: %s", tostring(accepted))
	end

	s.modBusy = false
	if s.destroyed then
		return
	end
	s.modResult = { Code = resultCode(called, accepted, code), At = serverNow() }
	scheduleModResultClear(s)
	refreshGarage(s)
	if s.open and s.tab == "Mods" then
		fetchModSnapshot(s) -- 설치된 개조·쿨다운을 곧바로 다시 보여 준다
		if s.open then
			fetchSnapshot(s) -- 소모된 파밍 부품 수도 다시 보여 준다
		end
	end
end

-- 탭 버튼: 개조 탭을 열면 곧바로 Mod.GetState 를 조회하고, 차고 탭으로 돌아가면 개조 스냅샷을 비운다.
local function onTabPressed(s: State, tab: any)
	if tab == "Refinery" then
		-- D-403: '정제소' 탭 = 북마크한 정제소별 소환 목록. 차고 창을 닫고 같은 자리에 정제소 창(북마크 모드)을 연다(새로 여는 쪽이 이긴다).
		local refinery: any = s.controllers.RefineryController
		if not s.destroyed and s.open and type(refinery) == "table" and type(refinery.openBookmarks) == "function" then
			refinery.openBookmarks()
		end
		return
	end
	if s.destroyed or not s.open or (tab ~= "Garage" and tab ~= "Mods") or s.tab == tab then
		return
	end
	s.tab = tab
	s.modPollAccumulator = 0
	if tab == "Garage" then
		s.modSnapshot = nil
		s.modResult = nil
	end
	local view = s.garageView
	if view ~= nil then
		view:SetTab(tab)
	end
	refreshGarage(s)
	if tab == "Mods" then
		task.spawn(fetchModSnapshot, s)
	end
end

-- 무기 선택 줄: 보유한 무기만 고를 수 있다(보유 판정은 서버 스냅샷의 OwnedWeapons — 서버가 설치 때 다시 검증한다).
local function onOptionPressed(s: State, itemId: any)
	if s.destroyed or not s.open or s.tab ~= "Mods" or type(itemId) ~= "string" then
		return
	end
	for _, option in computeMods(s, serverNow()).OptionRows do
		if option.ItemId == itemId then
			if option.Owned then
				s.selectedOption = itemId
				refreshGarage(s)
			end
			return
		end
	end
end

local function onClosePressed(s: State)
	if s.destroyed then
		return
	end
	closeWindow(s)
	refreshGarage(s)
end

-- PC 차고 키: 창 열기/닫기. 처리된 입력(채팅·메뉴)·글자 입력 중이면 무시하고, 열기 버튼이 보일 때(민간인·살아 있음)만 동작한다.
local function onInputBegan(s: State, input: InputObject, gameProcessed: boolean)
	if input.KeyCode ~= s.openKey then
		return
	end
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil or s.destroyed then
		return
	end
	if s.open then
		onClosePressed(s)
	else
		openWindow(s)
	end
end

----------------------------------------------------------------------
-- Heartbeat 연결 (창이 열려 있거나 토스트가 있는 동안만 하나)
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
	if not s.open then
		return
	end
	-- 창이 열린 동안 SnapshotPollSeconds 마다 다시 조회한다(이전 조회가 끝나기 전에는 쌓지 않는다)
	s.pollAccumulator += dt
	if s.pollAccumulator >= s.pollSeconds and not s.fetching then
		s.pollAccumulator = 0
		s.fetching = true
		task.spawn(function()
			fetchSnapshot(s)
			s.fetching = false
		end)
	end
	-- 개조 탭이 열려 있는 동안 Mod.Client.SnapshotPollSeconds 마다 Mod.GetState 를 다시 조회한다(이전 조회가 끝나기 전에는 쌓지 않는다)
	if s.tab == "Mods" then
		s.modPollAccumulator += dt
		if s.modPollAccumulator >= s.modClient.SnapshotPollSeconds and not s.modFetching then
			s.modPollAccumulator = 0
			s.modFetching = true
			task.spawn(function()
				fetchModSnapshot(s)
				s.modFetching = false
			end)
		end
	end
	-- 쿨다운 남은 초 글자: 쿨다운이 있는 동안(그리고 끝나는 프레임에 한 번 더) 다시 그린다
	local snapshot = s.snapshot
	local cooling = snapshot ~= nil and snapshot.CooldownEndsAt - serverNow() > 0
	local modSnapshot = s.modSnapshot
	if s.tab == "Mods" and modSnapshot ~= nil and modSnapshot.CooldownEndsAt - serverNow() > 0 then
		cooling = true -- 개조 설치 쿨다운 글자도 같은 규칙으로 다시 그린다
	end
	if cooling or s.cooldownShown then
		s.cooldownShown = cooling
		refreshGarage(s)
	end
end

syncHeartbeat = function(s: State)
	if s.destroyed or not (s.open or #s.toasts > 0) then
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
-- 서버 이벤트
----------------------------------------------------------------------

-- Farm.Result 하나를 처리한다. 형식이 틀리면 무시한다. 올렸으면 true.
local function handleResult(s: State, raw: any): boolean
	if s.destroyed then
		return false
	end
	local result = FarmUiState.parseResult(s.clientCfg, raw)
	if result == nil then
		return false
	end
	s.nextToastKey += 1
	table.insert(s.toasts, { Key = tostring(s.nextToastKey), Result = result, At = serverNow() })
	while #s.toasts > s.maxVisible do
		table.remove(s.toasts, 1) -- 동시에 보이는 수를 넘으면 가장 오래된 것부터 지운다
	end
	refreshToasts(s)
	return true
end

-- Farm.State 푸시 하나를 처리한다(형식·Seq 검사). 채택했으면 창을 다시 그린다.
local function handleState(s: State, raw: any): boolean
	if adoptSnapshot(s, raw) then
		refreshGarage(s)
		return true
	end
	return false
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
	local toast = s.toastView
	if toast ~= nil then
		toast:SetLayout(screen, s.mobile)
	end
	local garage = s.garageView
	if garage ~= nil then
		garage:SetLayout(screen, s.mobile)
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

-- View 둘을 만들고 신호를 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local toast = FarmToastView.new({ Parent = playerGui, Config = s.config })
	s.toastView = toast
	s.janitor:Add(toast)

	local garage = FarmGarageView.new({ Parent = playerGui, Config = s.config })
	s.garageView = garage
	s.janitor:Add(garage)
	s.janitor:Add(garage.OpenPressed:Connect(function()
		openWindow(s)
	end))
	s.janitor:Add(garage.ClosePressed:Connect(function()
		onClosePressed(s)
	end))
	s.janitor:Add(garage.SummonPressed:Connect(function(vehicleId: any)
		onSummonPressed(s, vehicleId)
	end))
	s.janitor:Add(garage.TabPressed:Connect(function(tab: any)
		onTabPressed(s, tab)
	end))
	s.janitor:Add(garage.InstallPressed:Connect(function(modId: any)
		onInstallPressed(s, modId)
	end))
	s.janitor:Add(garage.OptionPressed:Connect(function(itemId: any)
		onOptionPressed(s, itemId)
	end))

	watchCamera(s)
	refreshGarage(s) -- 접속 직후: 진영을 고르기 전에는 열기 버튼이 보이지 않는다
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
		connection:Disconnect()
		s.cameraConnection = nil
	end
	s.janitor:Cleanup()
	s.toastView = nil
	s.garageView = nil
end

local FarmController = {
	Name = "FarmController",
	Priority = 78,
}

function FarmController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "FarmController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local farmCfg: any = config.Farm
	local uiAll: any = config.Ui
	assert(
		type(farmCfg) == "table" and type(farmCfg.Client) == "table",
		"FarmController: Config.Farm.Client 가 없다"
	)
	assert(
		type(uiAll) == "table" and type(uiAll.FarmToast) == "table" and type(uiAll.FarmGarage) == "table",
		"FarmController: Config.Ui.FarmToast·FarmGarage 가 없다"
	)
	assert(
		type(uiAll.BuildMenu) == "table" and type(uiAll.ModTab) == "table",
		"FarmController: Config.Ui.BuildMenu·ModTab 이 없다(토스트 앵커·개조 탭)"
	)
	local modCfg: any = config.Mod
	assert(
		type(modCfg) == "table" and type(modCfg.Client) == "table" and type(modCfg.WeaponMount) == "table",
		"FarmController: Config.Mod.Client·WeaponMount 가 없다"
	)
	local client: any = farmCfg.Client
	local openKeyName: any = client.OpenKey
	assert(
		Validate.string(openKeyName, nil, 1),
		"FarmController: Config.Farm.Client.OpenKey 는 키 이름 문자열이어야 한다"
	)
	local keyOk, openKey = pcall(function()
		return (Enum.KeyCode :: any)[openKeyName]
	end)
	assert(
		keyOk and openKey ~= nil,
		"FarmController: Config.Farm.Client.OpenKey 가 Enum.KeyCode 에 없다: " .. tostring(openKeyName)
	)

	-- 차고 창의 부품 줄 순서: 획득 표의 Mod 항목(종류 → Sort → ID 순서)
	local modOrder: { string } = {}
	for _, entry in FarmLoot.entries(farmCfg.Loot, CivilianUnlocks :: any) do
		if entry.Kind == "Mod" then
			table.insert(modOrder, entry.Id)
		end
	end

	-- 개조 탭 무기 선택 줄 순서: 거치 허용 무기(Config.Mod.WeaponMount.Allowed 의 키)를 Data/Weapons.List 순으로
	local weaponOrder: { string } = {}
	for _, weaponId in WeaponsData.List do
		if modCfg.WeaponMount.Allowed[weaponId] ~= nil then
			table.insert(weaponOrder, weaponId)
		end
	end

	local s: State = {
		player = player,
		hudCtx = nil,
		janitor = Janitor.new(),
		config = config,
		clientCfg = client,
		modCfg = modCfg,
		modClient = modCfg.Client,
		toastUi = uiAll.FarmToast,
		data = ctx.Controllers.DataController,
		controllers = ctx.Controllers,
		modOrder = modOrder,
		weaponOrder = weaponOrder,
		openKey = openKey,
		waitTimeout = requiredSetting(client, "WaitForChildTimeout", "Config.Farm.Client"),
		pollSeconds = requiredSetting(client, "SnapshotPollSeconds", "Config.Farm.Client"),
		resultClearSeconds = requiredSetting(client, "ResultClearSeconds", "Config.Farm.Client"),
		toastSeconds = requiredSetting(client, "ToastSeconds", "Config.Farm.Client"),
		maxVisible = math.max(1, math.floor(requiredSetting(client, "MaxVisible", "Config.Farm.Client"))),
		toastView = nil,
		garageView = nil,
		toasts = {},
		nextToastKey = 0,
		snapshot = nil,
		lastSeq = nil,
		tab = "Garage",
		modSnapshot = nil,
		modLastSeq = nil,
		modResult = nil,
		modResultToken = 0,
		selectedOption = nil,
		modBusy = false,
		modFetching = false,
		modPollAccumulator = 0,
		result = nil,
		resultToken = 0,
		open = false,
		busy = false,
		fetching = false,
		pollAccumulator = 0,
		cooldownShown = false,
		mobile = isMobile(),
		heartbeat = nil,
		refreshQueued = false,
		cameraConnection = nil,
		destroyed = false,
	}
	state = s

	-- 입력(PC 차고 키). 열기 버튼·꺼내기 버튼·닫기 버튼은 View 신호로 들어온다.
	s.janitor:Add(UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		onInputBegan(s, input, gameProcessed)
	end))

	-- 내 진영·스폰 단계가 바뀔 때, 새 프로필 보기(해금)가 채택될 때만 차고 창을 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	for _, attribute in { Names.Attr.Faction, Names.Attr.SpawnPhase } do
		s.janitor:Add(player:GetAttributeChangedSignal(attribute):Connect(function()
			requestRefresh(s)
		end))
	end
	if s.data ~= nil then
		s.janitor:Add(s.data.ProfileChanged:Connect(function()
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

function FarmController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	task.spawn(subscribe, s, Names.Remote.FarmResult, handleResult)
	task.spawn(subscribe, s, Names.Remote.FarmState, handleState)

	if s.destroyed or s.garageView ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 파밍 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupViews(s, playerGui)
end

-- D-403: 차고 창을 열고 탭을 고른다("Garage" | "Mods"). 정제소 창의 탭 줄(차고·개조)을 누르면 RefineryController 가 부른다.
function FarmController.openGarage(tab: any)
	local s = state
	if s == nil or s.destroyed then
		return
	end
	openWindow(s)
	if s.open and tab == "Mods" then
		onTabPressed(s, "Mods")
	end
end

-- 차고 창이 열려 있으면 닫는다(없으면 아무것도 하지 않는다). 건설 창이 열릴 때 BuildController 가 부른다.
function FarmController.closeWindow()
	local s = state
	if s == nil or s.destroyed or not s.open then
		return
	end
	closeWindow(s)
	refreshGarage(s)
end

-- 시험·점검용 읽기 전용 접근
function FarmController.getToastView(): FarmToastView.View?
	local s = state
	return if s ~= nil then s.toastView else nil
end

function FarmController.getGarageView(): FarmGarageView.View?
	local s = state
	return if s ~= nil then s.garageView else nil
end

function FarmController.getState(): {
	Tab: string,
	ModLastSeq: number?,
	Open: boolean,
	Ticking: boolean,
	LastSeq: number?,
	ToastCount: number,
	ToastKeys: { string },
}?
	local s = state
	if s == nil then
		return nil
	end
	local keys: { string } = {}
	for _, toast in s.toasts do
		table.insert(keys, toast.Key)
	end
	return {
		Tab = s.tab,
		ModLastSeq = s.modLastSeq,
		Open = s.open,
		Ticking = s.heartbeat ~= nil,
		LastSeq = s.lastSeq,
		ToastCount = #s.toasts,
		ToastKeys = keys,
	}
end

return FarmController
