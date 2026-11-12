--!strict
-- [서버 서비스] ShopService: 상품 구매·괴수 업그레이드 확정, 해금·업그레이드 레벨 조회 계약. 계약: docs/stages/stage-2a.md §3.7, §6, §7
-- (D-029, D-036, D-037)
--
-- 이 파일은 얇은 연결부다. 규칙(검사 순서, 비용, 해금 판정)은 Logic/Shop 이 하고, 여기서는
--   리모트(Shop.Purchase / Shop.Upgrade) ↔ 규칙 호출 + 결과 적용(프로필 변경, 시그널, 로그)만 한다.
--
-- [핵심 불변식] "검사 → 차감 → 해금 기록"은 DataService.mutate 의 yield 없는 하나의 동기 구간이다. 그래서 같은 틱에 같은 상품을
-- 두 번 요청해도 한 번만 성공하고(두 번째는 AlreadyOwned), 포인트가 한 번 분만 있을 때 서로 다른 두 상품을 동시에 요청해도 하나만 성공한다
-- (이중 차감·이중 해금 없음). purchase / upgrade 안에는 task.wait, WaitForChild, 저장소 호출 같은 대기를 절대 넣지 않는다.
-- UnlockChanged / UpgradeChanged 는 프로필 갱신이 전부 끝난 뒤 맨 마지막에 발화한다(Signal 이 핸들러를 task.spawn 으로 바로 실행하므로,
-- 핸들러가 읽는 상태는 이미 최신이어야 한다).
--
-- 서버 권한: 클라이언트가 보내는 값은 상품 ID(와 업그레이드 ID) 문자열뿐이다. 가격·상품 진영·레벨 상한은 서버가
-- Config.Shop / UnlockCatalog 에서 읽고, 플레이어의 진영은 FactionService 에서 읽는다. 레이트 리밋은 Net 이 이미 처리했다
-- (걸리면 이 코드는 불리지 않고 클라이언트는 응답 없이 nil 을 받는다).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local Names = require(Shared:WaitForChild("Names"))
local Net = require(Shared:WaitForChild("Net"))
local UnlockCatalog = require(Shared:WaitForChild("UnlockCatalog"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Assets = require(Shared:WaitForChild("Assets"))
local Catalog = require(Shared:WaitForChild("Logic"):WaitForChild("Catalog"))
local ProfileSchema = require(Shared:WaitForChild("Logic"):WaitForChild("ProfileSchema"))
local Shop = require(Shared:WaitForChild("Logic"):WaitForChild("Shop"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Validate = require(Shared:WaitForChild("Util"):WaitForChild("Validate"))

type Context = {
	Config: any,
	Services: { [string]: any },
}

local ShopService = {}
ShopService.Name = "ShopService"
ShopService.Priority = 45

-- 구매 성공 직후(프로필 갱신 뒤)에 알린다. 모듈 로드 시점에 만들어 두므로 다른 서비스가 Init 에서 바로 :Connect 해도 된다.
--   :Connect(function(player: Player, itemId: string) end)
ShopService.UnlockChanged = Signal.new()
-- 괴수 업그레이드 성공 직후(프로필 갱신 뒤)에 알린다.
--   :Connect(function(player: Player, monsterId: string, upgradeId: string, newLevel: number) end)
ShopService.UpgradeChanged = Signal.new()

local Code = Shop.Code
local MAX_ID_LENGTH: number = Catalog.MAX_ID_LENGTH

-- DataService.mutate 가 실패했을 때 돌려주는 코드(계약: docs/stages/stage-2a.md §3.9)
local MUTATE_NOT_LOADED = "NotLoaded"

-- Logic/Shop 에 넘기는 환경. 가격표·업그레이드 곡선·진영 구매 토글은 전부 Config.Shop, 상품 목록은 UnlockCatalog 에서 읽는다.
local shopEnv: Shop.Env = {
	Catalog = UnlockCatalog,
	Shop = Config.Shop,
	Schema = ProfileSchema,
}

-- Init 에서 채운다. 그 전에 구매를 부르면 오류(프로그래밍 실수를 빨리 드러낸다)
local dataService: any = nil
local factionService: any = nil

local function assertReady()
	assert(dataService ~= nil and factionService ~= nil, "ShopService: Init 이전에 호출됐다")
end

-- 프로필을 바꾸지 못했을 때(mutate 가 (false, 코드)) 클라이언트에 줄 결과 코드. 프로필이 없으면 NotLoaded 이고,
-- 그 밖(중첩 호출 Busy, 규칙 함수의 오류 Error 는 DataService 가 되돌리고 로그를 남겼다)은 잠시 뒤 다시 시도하라는 Busy 로 알린다.
local function codeForMutateFailure(mutateCode: any): string
	if mutateCode == MUTATE_NOT_LOADED then
		return Code.NotLoaded
	end
	return Code.Busy
end

-- 규칙 함수가 돌려준 코드가 문자열이 아니면(내부 오류) Invalid 로 바꿔서 클라이언트가 항상 알려진 코드를 받게 한다.
local function knownCode(code: any): string
	if type(code) == "string" then
		return code
	end
	return Code.Invalid
end

-- 상품을 구매한다. Shop.Purchase 리모트가 부르는 것과 같은 경로다. 반환 (성공 여부, Logic/Shop.Code 중 하나).
-- 검증 순서: 인자 형식(Invalid) → 진영(서버 상태) → 프로필 안에서 규칙(NotFound → WrongFaction → AlreadyOwned → NotEnough).
function ShopService.purchase(player: Player, itemId: any): (boolean, string)
	assertReady()
	if not Validate.string(itemId, MAX_ID_LENGTH, 1) then
		return false, Code.Invalid
	end

	local faction: string? = factionService.getFaction(player)
	-- 하나의 동기 구간: 검사와 변경이 같은 mutate 안에서 끝난다. 구매는 바로 저장한다(Priority, 저장 합치기·간격은 DataService 가 지킨다).
	local ok, changedOrCode, code, info = dataService.mutate(player, function(profile: any): (boolean, string, any)
		local changed, resultCode, resultInfo = Shop.purchase(shopEnv, profile, faction, itemId)
		return changed, resultCode, resultInfo
	end, { Reason = "Purchase", Priority = true, Transactional = true })
	if not ok then
		return false, codeForMutateFailure(changedOrCode)
	end
	if changedOrCode ~= true then
		return false, knownCode(code) -- 실패 코드는 프로필을 바꾸지 않았다
	end

	local price = if type(info) == "table" and type(info.Price) == "number" then info.Price else 0
	Log.info("Shop", "%s 구매 %s (%d P)", player.Name, itemId, price)
	ShopService.UnlockChanged:Fire(player, itemId)
	return true, Code.Ok
end

-- 괴수 업그레이드를 구매한다(괴수마다 따로 저장, 다른 괴수로 승계되지 않는다). Shop.Upgrade 리모트가 부르는 것과 같은 경로다.
-- 검증 순서: 인자 형식(Invalid) → 진영(서버 상태) → 프로필 안에서 규칙(NotFound → WrongFaction → NotUnlocked → MaxLevel → NotEnough).
function ShopService.upgrade(player: Player, monsterId: any, upgradeId: any): (boolean, string)
	assertReady()
	if not Validate.string(monsterId, MAX_ID_LENGTH, 1) or not Validate.string(upgradeId, MAX_ID_LENGTH, 1) then
		return false, Code.Invalid
	end

	local faction: string? = factionService.getFaction(player)
	local ok, changedOrCode, code, info = dataService.mutate(player, function(profile: any): (boolean, string, any)
		local changed, resultCode, resultInfo = Shop.upgrade(shopEnv, profile, faction, monsterId, upgradeId)
		return changed, resultCode, resultInfo
	end, { Reason = "Upgrade", Priority = true, Transactional = true })
	if not ok then
		return false, codeForMutateFailure(changedOrCode)
	end
	if changedOrCode ~= true then
		return false, knownCode(code)
	end

	local price = if type(info) == "table" and type(info.Price) == "number" then info.Price else 0
	local newLevel = if type(info) == "table" and type(info.NewLevel) == "number" then info.NewLevel else 0
	Log.info("Shop", "%s 업그레이드 %s %s -> Lv%d (%d P)", player.Name, monsterId, upgradeId, newLevel, price)
	ShopService.UpgradeChanged:Fire(player, monsterId, upgradeId, newLevel)
	return true, Code.Ok
end

-- 상품이 해금돼 있는가. 기본 해금 상품은 프로필을 불러오기 전에도 true, 그 밖은 불러온 프로필 기준(로드 전이면 false).
-- 카탈로그에 없는 상품·문자열이 아닌 값은 false. 소환·꺼내 쓰기(5~10단계)가 게이트로 쓴다.
function ShopService.isUnlocked(player: Player, itemId: any): boolean
	assertReady()
	local ok, unlocked = dataService.query(player, function(profile: any): boolean
		return Shop.isUnlocked(shopEnv, profile, itemId)
	end)
	if ok then
		return unlocked == true
	end
	return Shop.isUnlocked(shopEnv, nil, itemId) -- 프로필이 없으면 기본 해금만 본다
end

-- 괴수의 업그레이드 레벨(0 ~ 최대 레벨, 괴수마다 따로). 프로필이 없거나 모르는 괴수·업그레이드면 0. 5단계가 능력치 계산에 쓴다.
function ShopService.getUpgradeLevel(player: Player, monsterId: any, upgradeId: any): number
	assertReady()
	local ok, level = dataService.query(player, function(profile: any): number
		return Shop.getUpgradeLevel(shopEnv, profile, monsterId, upgradeId)
	end)
	if ok and type(level) == "number" then
		return level
	end
	return 0
end

-- Shop.Purchase (RemoteFunction, C→S). 인자는 상품 ID 문자열뿐이다(여분의 인자는 무시). 반환 (ok, code).
-- 호출 시점에 ShopService.purchase 를 찾아서 부른다(Init 시점의 함수에 묶지 않는다).
local function handlePurchase(player: Player, itemId: any): (boolean, string)
	return ShopService.purchase(player, itemId)
end

-- Shop.Upgrade (RemoteFunction, C→S). 인자는 괴수 ID·업그레이드 ID 문자열뿐이다.
local function handleUpgrade(player: Player, monsterId: any, upgradeId: any): (boolean, string)
	return ShopService.upgrade(player, monsterId, upgradeId)
end

function ShopService.Init(ctx: Context)
	local data = ctx.Services.DataService
	local factions = ctx.Services.FactionService
	assert(
		data ~= nil and type(data.mutate) == "function" and type(data.query) == "function",
		"ShopService: DataService 가 필요하다(Priority 10 이 먼저 로드되어야 한다)"
	)
	assert(
		factions ~= nil and type(factions.getFaction) == "function",
		"ShopService: FactionService 가 필요하다(Priority 20 이 먼저 로드되어야 한다)"
	)
	dataService = data
	factionService = factions

	-- 이름마다 핸들러는 하나라서 Init 을 다시 불러도 연결이 겹치지 않는다(마지막 등록이 이긴다)
	Net.onServerInvoke(Names.Remote.ShopPurchase, handlePurchase)
	Net.onServerInvoke(Names.Remote.ShopUpgrade, handleUpgrade)
	Net.onServerInvoke(Names.Remote.EquipmentPreview, function(player: Player, id: any): boolean
		if not Validate.string(id, MAX_ID_LENGTH, 1) then
			return false
		end
		local item = UnlockCatalog.Items[id]
		local faction = factionService.getFaction(player)
		if item == nil or item.Faction ~= faction or faction == Names.Faction.Monster or item.Kind == "Mod" then
			return false
		end
		local gui = player:FindFirstChildOfClass("PlayerGui")
		if gui == nil then
			return false
		end
		local model = ModelFactory.create(if Assets.has(id) then id else "Debug_Box")
		model:SetAttribute("AssetId", id)
		model.Name = "EquipmentPreviewModel"
		local previous = gui:FindFirstChild(model.Name)
		if previous then
			previous:Destroy()
		end
		model.Parent = gui
		return true
	end)
end

return ShopService
