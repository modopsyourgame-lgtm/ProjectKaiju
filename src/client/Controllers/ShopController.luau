--!strict
-- [Roblox · 클라이언트] 상점·포인트 HUD 컨트롤러 (Priority 60).
-- 하는 일: 서버가 보낸 프로필 보기(DataController)와 내 진영(Player Attribute)을 모아 순수 규칙 ShopUiState.compute 로 화면 상태를 계산하고
--          View(PointsHudView, ShopView)에 그려 달라고 한다. 구매·업그레이드 버튼은 서버에 "요청"만 보내고, 화면은 서버 값(프로필 보기)이 돌아와야 바뀐다.
-- 하지 않는 일: 가격·진영·레벨 판정(서버가 한다. 비활성 버튼은 편의일 뿐이고 서버가 다시 검증한다), 표시 규칙(Logic/ShopUiState).
-- 클라이언트가 서버에 보내는 값은 상품 ID(와 괴수·업그레이드 ID) 문자열뿐이다(가격·진영·레벨은 서버가 읽는다).
-- 차량 소환 버튼에서 장비 탭을 열고 건설·차고 창을 열 때 패널을 닫을 수 있다. 계약: docs/stages/stage-2a.md §3.12.
--
-- 수명주기: Init 에서 View 를 만들고 입력·Attribute·프로필 시그널을 연결한다(대기 금지). PlayerGui 가 아직 없으면 Start 가 기다려서 만든다.
-- 갱신은 이벤트가 있을 때만 한다: 프로필·Attribute 변경은 같은 프레임 안에서 모아서 한 번만(task.defer). 매 프레임 갱신은 없다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local UnlockCatalog = require(Shared:WaitForChild("UnlockCatalog"))
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Weapons = require(Shared:WaitForChild("EquipmentData")).Rifles
local Shop = require(Shared:WaitForChild("Logic"):WaitForChild("Shop"))
local ShopUiState = require(Shared:WaitForChild("Logic"):WaitForChild("ShopUiState"))
local FarmUiState = require(Shared:WaitForChild("Logic"):WaitForChild("FarmUiState"))
local VehicleRules = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleRules"))
local Janitor = require(Shared:WaitForChild("Util"):WaitForChild("Janitor"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

local PointsHudView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("PointsHudView"))
local ShopView = require(script.Parent.Parent:WaitForChild("Ui"):WaitForChild("ShopView"))

type Context = {
	Config: any,
	Controllers: { [string]: any },
}

type State = {
	player: Player,
	janitor: Janitor.Janitor, -- 이 컨트롤러가 만든 모든 연결·View 를 모아서 정리한다
	config: any, -- 집계 Config
	data: any, -- DataController (getProfile 만 쓴다)
	controllers: { [string]: any },
	farm: FarmUiState.Snapshot?,
	messageClearSeconds: number, -- 결과 메시지를 지우는 시간
	waitTimeout: number, -- WaitForChild 대기 한도
	hud: PointsHudView.View?,
	shop: ShopView.View?,
	open: boolean, -- 상점 패널이 열려 있다
	busy: boolean, -- 요청이 서버 응답을 기다리는 중(중복 클릭 방지)
	previewToken: number,
	resultMessage: string, -- 마지막 구매·업그레이드 결과 메시지(일정 시간 뒤 비운다)
	messageToken: number, -- 낡은 '메시지 지우기' 예약을 무시하기 위한 번호
	refreshQueued: boolean, -- 같은 프레임의 여러 변경을 한 번의 갱신으로 합치는 표시
	destroyed: boolean,
}

local LOG_TAG = "Shop"

-- 서버가 호출 제한으로 응답하지 않을 때(첫 반환값 nil)나 통신 오류일 때 클라이언트가 쓰는 코드. Config.Strings.Shop.Result.Throttled 와 같은 이름.
local CODE_THROTTLED = "Throttled"

local state: State? = nil

----------------------------------------------------------------------
-- 읽기 도우미 (서버 값은 표시용이므로 형식만 방어적으로 확인한다)
----------------------------------------------------------------------

-- 내 진영(Player Attribute). 진영 선택 전에는 서버가 설정하지 않으므로 nil.
local function readFaction(player: Player): string?
	local value = player:GetAttribute(Names.Attr.Faction)
	if Validate.string(value, nil, 1) then
		return value :: string
	end
	return nil
end

-- Config.Ui.Shop 의 수치(코드에는 수치를 두지 않는다). 없거나 음수면 Config 실수이므로 빨리 드러낸다.
local function requiredSetting(ui: any, key: string): number
	local value = ui[key]
	assert(
		Validate.number(value, 0),
		"ShopController: Config.Ui.Shop." .. key .. " 는 0 이상의 숫자여야 한다"
	)
	return value :: number
end

----------------------------------------------------------------------
-- 화면 갱신
----------------------------------------------------------------------

-- 프로필 보기 + 내 진영으로 화면 상태를 계산해서 View 에 반영한다. 진영을 고르기 전에는 HUD·열기 버튼을 숨긴다(그때는 진영 선택 화면이 덮고 있다).
local function refresh(s: State)
	local shop, hud = s.shop, s.hud
	if shop == nil or hud == nil or s.destroyed then
		return
	end
	local faction = readFaction(s.player)
	local profile = s.data.getProfile()
	local character = s.player.Character
	local disguised = character and character:GetAttribute(Names.Attr.KaijuDisguised) == true
	if disguised then
		profile = table.clone(profile or {})
		profile.Unlocked = table.clone(profile.Unlocked or {})
		for id, item in UnlockCatalog.Items do
			if item.Faction == Names.Faction.Civilian and item.Kind == "Vehicle" then
				profile.Unlocked[id] = true
			end
		end
	end
	local viewModel = ShopUiState.compute({
		Catalog = UnlockCatalog,
		Shop = s.config.Shop,
		Strings = s.config.Strings,
		Profile = profile,
		MyFaction = faction,
		Equipment = s.config.Equipment,
		Vehicles = Vehicles,
		Weapons = Weapons,
		FarmVehicles = if s.farm ~= nil then s.farm.Vehicles else nil,
		SummonCost = function(price)
			if disguised then
				return 0
			end
			return VehicleRules.summonCost(price, s.config.Vehicle.Summon.CostFraction)
		end,
		Alive = s.player:GetAttribute(Names.Attr.SpawnPhase) == "Alive",
	})
	local hasFaction = faction ~= nil
	if not hasFaction and s.open then
		s.open = false -- 진영이 없는데 패널이 열려 있을 수는 없다
	end
	shop:Render(viewModel)
	shop:SetOpenButtonVisible(hasFaction)
	shop:SetOpen(s.open)
	hud:Render(viewModel.PointsText)
	hud:SetVisible(hasFaction)
end

-- 같은 프레임에 여러 번 일어난 변경(프로필, Attribute 등)을 한 번의 갱신으로 합친다.
local function requestRefresh(s: State)
	if s.refreshQueued or s.destroyed then
		return
	end
	s.refreshQueued = true
	task.defer(function()
		s.refreshQueued = false
		refresh(s)
	end)
end

-- 결과 메시지를 보여 주고 MessageClearSeconds 뒤에 지운다(빈 문자열이면 바로 지운다).
local function setResultMessage(s: State, text: string)
	s.messageToken += 1
	s.resultMessage = text
	local shop = s.shop
	if shop ~= nil then
		shop:SetMessage(text)
	end
	if text == "" then
		return
	end
	local token = s.messageToken
	task.delay(s.messageClearSeconds, function()
		-- 그 사이 새 메시지가 나왔거나 정리됐다면 낡은 예약이므로 무시한다
		if s.destroyed or s.messageToken ~= token then
			return
		end
		s.resultMessage = ""
		local current = s.shop
		if current ~= nil then
			current:SetMessage("")
		end
	end)
end

----------------------------------------------------------------------
-- 사용자 입력
----------------------------------------------------------------------

-- 서버 응답 (ok: boolean, code: string) → 결과 코드. nil(호출 제한)·통신 오류·형식 불량은 코드로 바꾼다.
local function resultCode(called: boolean, accepted: any, code: any): string
	if not called or type(accepted) ~= "boolean" then
		return CODE_THROTTLED -- 응답 없음·통신 오류는 "잠시 후 다시 시도하세요"
	end
	if Validate.string(code, nil, 1) then
		return code :: string
	end
	if accepted then
		return Shop.Code.Ok
	end
	return Shop.Code.Invalid
end

-- 구매·업그레이드 요청 하나. 서버에 요청만 보내고(문자열 ID 만), 응답 코드를 메시지로 보여 준다. 응답을 기다리는 동안 모든 버튼이 잠긴다.
-- 화면(포인트·해금)은 서버가 보내는 프로필 보기(DataController.ProfileChanged)가 오면 바뀐다.
local function sendRequest(s: State, remote: string, ...: string)
	local shop = s.shop
	if shop == nil or s.destroyed or s.busy then
		return
	end
	s.busy = true
	shop:SetBusy(true)

	-- 응답: (ok: boolean, code: string). 호출 제한에 걸리면 서버가 응답하지 않아 첫 반환값이 nil 이다.
	local called, accepted, code = pcall(Net.invokeServer, remote, ...)
	if not called then
		Log.warn(LOG_TAG, "요청 실패(%s): %s", remote, tostring(accepted))
	end

	s.busy = false
	if s.destroyed then
		return
	end
	shop:SetBusy(false)
	if remote == Names.Remote.EquipmentRifle then
		setResultMessage(
			s,
			if called and accepted == true
				then s.config.Equipment.RifleEquipped
				else s.config.Equipment.RifleUnavailable
		)
	elseif remote == Names.Remote.VehicleSummon then
		local results = s.config.Strings.Vehicle.Results
		setResultMessage(s, results[resultCode(called, accepted, code)] or results.Error)
	else
		setResultMessage(s, ShopUiState.messageFor(s.config.Strings, resultCode(called, accepted, code)))
	end
end

local function onPurchaseRequested(s: State, itemId: any, equip: boolean?, summon: boolean?)
	if type(itemId) ~= "string" then
		return
	end
	if summon then
		sendRequest(s, Names.Remote.VehicleSummon, itemId, "Nearby")
	else
		sendRequest(s, if equip then Names.Remote.EquipmentRifle else Names.Remote.ShopPurchase, itemId)
	end
end

local function onUpgradeRequested(s: State, monsterId: any, upgradeId: any)
	if type(monsterId) ~= "string" or type(upgradeId) ~= "string" then
		return
	end
	sendRequest(s, Names.Remote.ShopUpgrade, monsterId, upgradeId)
end

local function adoptFarm(s: State, raw: any)
	if s.destroyed or not s.open or readFaction(s.player) ~= Names.Faction.Civilian then
		return
	end
	local snapshot = FarmUiState.parseSnapshot(s.config.Farm.Client, raw)
	if snapshot and FarmUiState.acceptSnapshot(if s.farm then s.farm.Seq else nil, snapshot.Seq) then
		s.farm = snapshot
		requestRefresh(s)
	end
end

local function onOpenRequested(s: State, group: string?)
	if s.destroyed or readFaction(s.player) == nil then
		return
	end
	local build = s.controllers.BuildController
	if build and type(build.closeAll) == "function" then
		build.closeAll()
	end
	local farm = s.controllers.FarmController
	if farm and type(farm.closeWindow) == "function" then
		farm.closeWindow()
	end
	local refinery = s.controllers.RefineryController
	if refinery and type(refinery.closeWindow) == "function" then
		refinery.closeWindow() -- D-403: 정제소 창도 같은 층의 모달이다
	end
	s.open = true
	if group and s.shop then
		s.shop:SelectGroup(group)
	end
	setResultMessage(s, "")
	refresh(s)
	if readFaction(s.player) == Names.Faction.Civilian then
		task.spawn(function()
			local ok, result = pcall(Net.invokeServer, Names.Remote.FarmGetState)
			if ok then
				adoptFarm(s, result)
			end
		end)
	end
end

local function onCloseRequested(s: State)
	if s.destroyed then
		return
	end
	s.open = false
	s.farm = nil
	setResultMessage(s, "")
	refresh(s)
end

----------------------------------------------------------------------
-- 수명주기
----------------------------------------------------------------------

-- View 를 만들고 입력을 연결한다. 대기하지 않는다(PlayerGui 는 호출한 쪽이 구해서 넘긴다).
local function setupViews(s: State, playerGui: Instance)
	local hud = PointsHudView.new({ Parent = playerGui, Config = s.config })
	s.hud = hud
	s.janitor:Add(hud)

	local shop = ShopView.new({ Parent = playerGui, Config = s.config })
	s.shop = shop
	s.janitor:Add(shop)
	s.janitor:Add(shop.PurchaseRequested:Connect(function(itemId: any, equip: boolean?, summon: boolean?)
		onPurchaseRequested(s, itemId, equip, summon)
	end))
	s.janitor:Add(shop.PreviewRequested:Connect(function(id: string)
		s.previewToken += 1
		local token = s.previewToken
		local ok, accepted = pcall(Net.invokeServer, Names.Remote.EquipmentPreview, id)
		if not ok or accepted ~= true then
			return
		end
		local deadline = os.clock() + s.waitTimeout
		while not s.destroyed and s.open and s.previewToken == token and os.clock() < deadline do
			local model = playerGui:FindFirstChild("EquipmentPreviewModel")
			if model and model:IsA("Model") and model:GetAttribute("AssetId") == id then
				shop:SetPreview(id, model)
				return
			end
			task.wait()
		end
	end))
	s.janitor:Add(shop.UpgradeRequested:Connect(function(monsterId: any, upgradeId: any)
		onUpgradeRequested(s, monsterId, upgradeId)
	end))
	s.janitor:Add(shop.OpenRequested:Connect(function()
		onOpenRequested(s)
	end))
	s.janitor:Add(shop.CloseRequested:Connect(function()
		onCloseRequested(s)
	end))
	task.spawn(function()
		local ok, connection = pcall(Net.onClientEvent, Names.Remote.FarmState, function(raw)
			adoptFarm(s, raw)
		end)
		if ok then
			if s.destroyed then
				connection:Disconnect()
			else
				s.janitor:Add(connection)
			end
		end
	end)
	refresh(s) -- 접속 직후: 포인트 '-', 불러오는 중(프로필을 받으면 requestRefresh 가 다시 그린다)
end

local function teardown(s: State)
	if s.destroyed then
		return
	end
	s.destroyed = true
	s.janitor:Cleanup()
	s.hud = nil
	s.shop = nil
end

local ShopController = {
	Name = "ShopController",
	Priority = 60,
}

function ShopController.Init(ctx: Context)
	local player = Players.LocalPlayer
	assert(player ~= nil, "ShopController: LocalPlayer 가 없다")
	local config: any = ctx.Config
	local ui: any = config.Ui.Shop
	local data: any = ctx.Controllers.DataController
	assert(data ~= nil, "ShopController: DataController 가 필요하다(Priority 10)")

	local s: State = {
		player = player,
		janitor = Janitor.new(),
		config = config,
		data = data,
		controllers = ctx.Controllers,
		messageClearSeconds = requiredSetting(ui, "MessageClearSeconds"),
		waitTimeout = requiredSetting(ui, "WaitForChildTimeout"),
		hud = nil,
		shop = nil,
		open = false,
		busy = false,
		previewToken = 0,
		resultMessage = "",
		messageToken = 0,
		refreshQueued = false,
		destroyed = false,
	}
	state = s

	-- 새 프로필 보기가 채택될 때, 내 진영이 바뀔 때만 다시 계산한다(Attribute 는 서버가 설정하고 클라이언트는 읽기만 한다).
	s.janitor:Add(data.ProfileChanged:Connect(function()
		requestRefresh(s)
	end))
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.Faction):Connect(function()
		s.farm = nil
		requestRefresh(s)
	end))
	s.janitor:Add(player:GetAttributeChangedSignal(Names.Attr.SpawnPhase):Connect(function()
		if player:GetAttribute(Names.Attr.SpawnPhase) ~= "Alive" then
			s.farm = nil
		end
		requestRefresh(s)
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

function ShopController.Start(_ctx: Context)
	local s = state
	if s == nil or s.destroyed or s.shop ~= nil then
		return
	end
	local playerGui = s.player:WaitForChild("PlayerGui", s.waitTimeout)
	if playerGui == nil then
		Log.error(LOG_TAG, "PlayerGui 를 찾지 못해 상점 화면을 만들 수 없다")
		return
	end
	if s.destroyed then
		return
	end
	setupViews(s, playerGui)
end

function ShopController.openVehicles(): boolean
	local s = state
	if s == nil or s.destroyed or s.shop == nil or readFaction(s.player) ~= Names.Faction.Military then
		return false
	end
	onOpenRequested(s, "Tank")
	return true
end

function ShopController.closeWindow()
	local s = state
	if s ~= nil and s.open then
		onCloseRequested(s)
	end
end

return ShopController
