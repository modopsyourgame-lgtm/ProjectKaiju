--!strict
-- [Roblox · 서버] VehicleBody: ModelFactory 모델 → 차량 몸(좌석·탑승 역할·Attribute·태그·배치). 계약: docs/stages/stage-6a.md §3.8, 결정 D-129~D-140.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(VehicleService 가 읽어 쓴다, MonsterBody 와 같은 규약). 3D 디자인은 만들지 않는다: 모양은 Assets/Vehicles 의 회색 박스 + 이름표(ModelFactory)이고,
-- 여기서는 그 모델의 좌석에 역할·탑승 역할를 붙이고 Attribute·태그를 설정한 뒤 Workspace/Vehicles 아래에 놓을 뿐이다. 코드에서 Instance.new("Part") 로 차량을 즉석에서 만들지 않는다(폴더·프롬프트·폭발 제외).
-- 순서가 계약이다: 좌석·충돌 → Attribute → 태그 → ModelStreamingMode → PivotTo → Parent(맨 마지막) → 서버 네트워크 소유권.
-- 모든 수치는 Config.Vehicle(Board·Service·Stats). 차량 위치 높이는 호출자(VehicleService·DefaultVehicles)가 정하고, 여기서는 바닥 오프셋만 잰다(bottomOffset).

local CollectionService = game:GetService("CollectionService")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("Config"))
local ModelFactory = require(Shared:WaitForChild("ModelFactory"))
local Names = require(Shared:WaitForChild("Names"))
local VehiclesData = require(Shared:WaitForChild("EquipmentData")).Vehicles
local Vehicles = require(Shared:WaitForChild("EquipmentData")).Vehicles
local VehicleRules = require(Shared:WaitForChild("Logic"):WaitForChild("VehicleRules"))
local Log = require(Shared:WaitForChild("Util"):WaitForChild("Log"))
local CollisionBody = require(script.Parent:WaitForChild("CollisionBody"))

local VehicleBody = {}
VehicleBody.BulletGroup = "VehicleBullet"
local WINDOW_GROUP = "VehicleWindow"

-- 창문 판정 상자는 총기 레이에서만 보인다.
function VehicleBody.initBulletGroups()
	for _, group in { VehicleBody.BulletGroup, WINDOW_GROUP } do
		if not PhysicsService:IsCollisionGroupRegistered(group) then
			PhysicsService:RegisterCollisionGroup(group)
		end
	end
	PhysicsService:CollisionGroupSetCollidable(WINDOW_GROUP, "Default", false)
	PhysicsService:CollisionGroupSetCollidable(WINDOW_GROUP, VehicleBody.BulletGroup, true)
end

local function addWindowRegions(model: Model, body: BasePart, id: string)
	local cfg = Config.Vehicle.Windows
	local info = VehiclesData.Info[id]
	local regions = if info.Geometry then info.Geometry.Windows else cfg.Placeholder[id]
	if not cfg[info.Faction] then
		return
	end
	if not model:GetAttribute("IsPlaceholder") then
		for _, part in model:GetDescendants() do
			if
				part:IsA("BasePart")
				and not part.CanQuery
				and not part.CanCollide
				and (part.Name == Names.Tag.Window or CollectionService:HasTag(part, Names.Tag.Window))
			then
				part.CollisionGroup = WINDOW_GROUP
				part.CanQuery = true
			end
		end
		return
	end
	if regions == nil then
		return
	end
	for _, region in regions do
		local offset, size = region.Offset, region.Size
		offset = CollisionBody.windowOffset(model, offset, size)
		local part = Instance.new("Part")
		part.Name = Names.Tag.Window
		part.Size = Vector3.new(size[1], size[2], size[3])
		part.CFrame = body.CFrame * CFrame.new(offset[1], offset[2], offset[3])
		part.Transparency = 1
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = true
		part.CastShadow = false
		part.Massless = true
		part.CollisionGroup = WINDOW_GROUP
		CollectionService:AddTag(part, Names.Tag.Window)
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = body
		weld.Part1 = part
		weld.Parent = part
		part.Parent = model
	end
end

-- env.Parent = 차량 Model 을 붙일 폴더(없으면 Workspace/Vehicles 를 만들어 쓴다). 시험·Studio 용으로 바꿀 수 있다.
export type Env = { Parent: Instance? }

-- opts.Owner = 소유자 UserId(소환 차량), opts.Default = 맵 기본 차량 표시, opts.Lift = nil 이면 cframe 이 곧 모델 피벗,
-- 숫자이면 cframe 은 "바닥 접점"(차체 바닥이 닿을 곳, 방향은 차량 방향)이고 피벗 = cframe × (바닥 오프셋 + Lift) 위.
-- opts.Farmed(10a) = 소유자 장부 세대 번호(숫자): 파밍 권리로 소환한 차량이면 Attr VehicleFarmed 와 Tag Farmed 를 Parent 전에 단다(해금 소환·기본 차량은 nil — 표식 없음)
export type Options = { Owner: number?, Default: boolean?, Lift: number?, Farmed: number? }

-- 좌석 한 칸(VehicleService 가 SeatRecord 를 만드는 재료)
export type SeatEntry = { Part: BasePart, Name: string, Role: string }

local LOG_TAG = "Vehicle"
local ROLE_DRIVER = "Driver"
local SEAT_CLASS_DRIVER = "VehicleSeat"
local SEAT_CLASS_PASSENGER = "Seat"
local CLASS_AIR = "Air"

-- Workspace/Vehicles 폴더(없으면 만든다)
function VehicleBody.ensureFolder(): Instance
	local folder = workspace:FindFirstChild(Names.Folder.Vehicles)
	if folder == nil then
		local made = Instance.new("Folder")
		made.Name = Names.Folder.Vehicles
		made.Parent = workspace
		folder = made
	end
	return folder :: Instance
end

-- 차체 바닥이 모델 피벗보다 얼마나 아래인가(= 피벗 높이 - 경계 상자 아랫면). 회전 없이(요 회전만) 서 있는 모델을 가정한다. 배치 전에(부모 없는 상태로) 잰다.
function VehicleBody.bounds(model: Model): (CFrame, Vector3)
	return ModelFactory.getBounds(model)
end

function VehicleBody.bottomOffset(model: Model): number
	local boxCFrame, boxSize = VehicleBody.bounds(model)
	return model:GetPivot().Position.Y - (boxCFrame.Position.Y - boxSize.Y / 2)
end

-- 좌석마다 종류 확인 → 역할 Attribute·Disabled = true·탑승 역할. 없거나 종류가 다른 좌석은 경고 후 건너뛴다.
local function setupSeats(model: Model, vehicleId: string): { SeatEntry }
	local seats: { SeatEntry } = {}
	local capacity = (Config.Vehicle.Stats[vehicleId] :: any).SeatCapacity
	for index, name in VehicleRules.seatNames(VehiclesData, vehicleId) do
		local role = VehicleRules.seatRole(VehiclesData, vehicleId, name)
		local part = model:FindFirstChild(name)
		if part == nil or role == nil then
			Log.warn(LOG_TAG, "%s: 좌석 %s 를 찾지 못했다(건너뜀)", vehicleId, name)
		else
			local expectedClass = if role == ROLE_DRIVER then SEAT_CLASS_DRIVER else SEAT_CLASS_PASSENGER
			if not part:IsA(expectedClass) then
				Log.warn(LOG_TAG, "%s: 좌석 %s 는 %s 여야 한다(건너뜀)", vehicleId, name, expectedClass)
			else
				local seat = part :: BasePart
				if capacity ~= nil and role ~= ROLE_DRIVER and index > capacity then
					(seat :: any).Disabled = true
					continue
				end
				seat:SetAttribute(Names.Attr.VehicleSeatRole, role);
				(seat :: any).Disabled = true -- 비어 있는 동안 늘 true(접촉 앉기 차단). 탑승 승인 때만 잠깐 푼다
				if role == ROLE_DRIVER then
					-- VehicleSeat 기본 HeadsUpDisplay(엔진 속도계)는 true 라서 프로젝트 운전 HUD 와 겹친다 → 끈다
					(seat :: any).HeadsUpDisplay = false
					if VehiclesData.Info[vehicleId].Class == CLASS_AIR then
						-- 항공기(D-371): 좌석 기본 입력(Throttle/Steer)이 바퀴·모터를 아무것도 돌리지 못하게 끈다. 항공기는 클라이언트 항공 제약으로만 움직인다.
						-- 0 은 조정 수치가 아니라 "구동 끔"이다(고정값).
						local driverSeat = seat :: any
						driverSeat.MaxSpeed = 0
						driverSeat.Torque = 0
						driverSeat.TurnSpeed = 0
					end
				end
				table.insert(seats, {
					Part = seat,
					Name = name,
					Role = role,
				})
			end
		end
	end
	return seats
end

-- 차량 Model 을 만든다. 돌려주는 값: (Model, 좌석 목록). 오류가 나면 만들던 모델을 파괴하고 error 를 다시 던진다(호출자가 pcall).
function VehicleBody.create(env: Env?, vehicleId: string, cframe: CFrame, opts: Options?): (Model, { SeatEntry })
	local options: Options = opts or {}
	local model: Model? = nil
	local ok, resultOrError, seatsOrNil = pcall(function(): (Model, { SeatEntry })
		local made = ModelFactory.create(vehicleId, true)
		model = made
		local primary = made.PrimaryPart
		if primary == nil then
			error("차량 모델에 PrimaryPart 가 없다: " .. vehicleId)
		end
		local maxHealth = VehicleRules.maxHealth(Config.Vehicle, vehicleId)
		if maxHealth == nil then
			error("Config.Vehicle.Stats 에 MaxHealth 가 없다: " .. vehicleId)
		end
		for _, descendant in made:GetDescendants() do
			if descendant:IsA("BasePart") then
				(descendant :: BasePart).Anchored = false -- 플레이스홀더도 실제 모델도 서버 소유권으로 움직이게
			end
		end

		-- 1) 좌석·충돌
		CollisionBody.apply(made)
		if Vehicles.Info[vehicleId].FlightModel == "Rotary" and made:GetAttribute("IsPlaceholder") then
			local rotor = made:FindFirstChild("Rotor")
			local weld = rotor and rotor:FindFirstChildOfClass("WeldConstraint")
			if rotor and rotor:IsA("BasePart") and weld and weld.Part0 == primary then
				rotor.CanCollide, rotor.CanTouch, rotor.CanQuery, rotor.Massless = false, false, false, true
				local motor = Instance.new("Motor6D")
				motor.Name = Config.Helicopter.Rotors.MotorName
				motor.Part0, motor.Part1 = primary, rotor
				motor.C0 = primary.CFrame:ToObjectSpace(rotor.CFrame)
				weld:Destroy()
				motor.Parent = rotor
			end
		end
		local seats = setupSeats(made, vehicleId)

		-- 2) Attribute
		made:SetAttribute(Names.Attr.VehicleId, vehicleId)
		if VehicleRules.hideOccupants(Config.Vehicle, vehicleId, Vehicles.Info[vehicleId]) then
			made:SetAttribute(Names.Attr.VehicleHideOccupants, true)
		end
		made:SetAttribute(Names.Attr.VehicleMaxHealth, maxHealth)
		made:SetAttribute(Names.Attr.VehicleHealth, maxHealth)
		if options.Owner ~= nil then
			made:SetAttribute(Names.Attr.OwnerUserId, options.Owner)
		end
		if options.Default == true then
			made:SetAttribute(Names.Attr.VehicleDefault, true)
		end
		if options.Farmed ~= nil then
			made:SetAttribute(Names.Attr.VehicleFarmed, options.Farmed)
		end

		-- 3) 태그
		CollectionService:AddTag(made, Names.Tag.Vehicle)
		if options.Farmed ~= nil then
			CollectionService:AddTag(made, Names.Tag.Farmed)
		end

		-- 4) 스트리밍 모드(운전자·탑승자 클라이언트에 차체가 통째로 가게)
		pcall(function()
			made.ModelStreamingMode = Enum.ModelStreamingMode[Config.Vehicle.Service.ModelStreamingMode]
		end)

		-- 5) 위치(부모 없는 상태에서 바닥 오프셋을 재고 놓는다)
		if options.Lift ~= nil then
			made:PivotTo(cframe * CFrame.new(0, VehicleBody.bottomOffset(made) + options.Lift, 0))
		else
			made:PivotTo(cframe)
		end
		addWindowRegions(made, primary, vehicleId)

		-- 6) 부모는 마지막
		local parent = if env ~= nil and env.Parent ~= nil then env.Parent else VehicleBody.ensureFolder()
		made.Parent = parent

		-- 7) 서버 소유(운전자가 앉기 전까지)
		pcall(function()
			primary:SetNetworkOwner(nil)
		end)
		return made, seats
	end)
	if not ok then
		if model ~= nil then
			(model :: Model):Destroy()
		end
		error(tostring(resultOrError), 0)
	end
	return resultOrError :: Model, seatsOrNil :: { SeatEntry }
end

return VehicleBody
