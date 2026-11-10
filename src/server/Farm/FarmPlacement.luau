--!strict
-- [Roblox · 서버] FarmPlacement: 민간 차량 소환 자리 점검(플레이어 앞 지면의 빈자리). 계약: docs/stages/stage-10a.md §3.7 ②, 결정 D-252.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(VehicleService 가 읽어 쓴다 — 서비스끼리가 아니라 서비스 ↔ 자기 도우미라 require 해도 된다).
-- 규칙(후보 위치·지면 판정·점검 상자 크기)은 순수 모듈 Logic/FarmSummon 이 한다. 여기서는 Roblox 공간 질의(Raycast·GetPartBoundsInBox)를 후보마다 부르고 결과를 규칙의 입력으로 바꾸기만 한다.
-- 후보마다 질의는 최대 둘이다: 아래로 Raycast 1회(지면 높이·법선·물) → 앞 단계를 통과하면 점검 상자 1회. 소환 1회당 최대 #Candidates 회(13단계 성능 계약).
-- 시선은 클라이언트 카메라가 아니라 서버가 아는 루트 LookVector 의 수평 성분이다(D-252). 질의에서 소환자 캐릭터와 대체될 이전 소환 차량은 뺀다(자기 몸·곧 디스폰될 옛 차량이 새 차량 자리를 막지 않게).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local FarmSummon = require(Shared:WaitForChild("Logic"):WaitForChild("FarmSummon"))

local FarmPlacement = {}

-- Origin = 소환자 루트 위치, Look = 루트 LookVector(수평 성분만 쓴다), BodySize = Assets/Vehicles[ID].Size({ x, y, z } 배열), Character = 소환자 캐릭터(없을 수 있다),
-- Replaced = 이번 소환 성공 직후 디스폰될 이전 소환 차량 모델들(없을 수 있다). 점검 시점엔 아직 월드에 있지만 곧 사라지므로 점검 상자에서 뺀다(지면 Raycast 가 차량 폴더를 빼는 것과 맞춘다).
export type Request = {
	Farm: any, -- Config.Farm.Summon
	Origin: Vector3,
	Look: Vector3,
	BodySize: any,
	Character: Instance?,
	Replaced: { Instance }?,
}

-- X, Z = 놓을 수평 위치, GroundY = 그 자리의 지면 높이(차량 바닥 접촉 높이), Yaw = Angles(0, rad(Yaw), 0) 의 도(차량이 소환자 시선을 향한다), Index = 통과한 후보 번호
export type Placement = { X: number, Z: number, GroundY: number, Yaw: number, Index: number }

-- 첫 통과 후보의 자리. 모두 막혔으면 nil(호출자가 NoSpace 로 거절한다). 둘째 반환값 = 후보마다의 거절 사유(진단용, 통과한 자리까지의 것)
function FarmPlacement.find(request: Request): (Placement?, { string })
	local farm = request.Farm
	local origin = request.Origin
	local look = request.Look
	local candidates = FarmSummon.candidates(
		farm,
		{ x = origin.X, y = origin.Y, z = origin.Z },
		{ x = look.X, z = look.Z }
	)
	local box = FarmSummon.probeBox(farm, request.BodySize)
	local boxSize = Vector3.new(box.Size.x, box.Size.y, box.Size.z)

	-- 지면 Raycast: 차량 폴더(이미 있는 차량 — 지면이 아니다)와 소환자 캐릭터는 뺀다. 물 위는 물로 읽어야 하므로 IgnoreWater = false.
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	local rayExclude: { Instance } = {}
	local vehiclesFolder = workspace:FindFirstChild(Names.Folder.Vehicles)
	if vehiclesFolder ~= nil then
		table.insert(rayExclude, vehiclesFolder)
	end
	local overlapExclude: { Instance } = {}
	if request.Character ~= nil then
		table.insert(rayExclude, request.Character)
		table.insert(overlapExclude, request.Character)
	end
	for _, replacedModel in request.Replaced or {} do
		table.insert(overlapExclude, replacedModel)
	end
	rayParams.FilterDescendantsInstances = rayExclude
	rayParams.IgnoreWater = false
	-- 점검 상자: 소환자 캐릭터와 대체될 이전 소환 차량만 뺀다(다른 차량·물체는 그대로 막는다). 충돌하지 않는 파트는 막지 않는다(RespectCanCollide + 아래에서 CanCollide 를 한 번 더 센다).
	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Exclude
	overlapParams.FilterDescendantsInstances = overlapExclude
	overlapParams.RespectCanCollide = true

	local footY = origin.Y - farm.RootToFoot
	local rayDirection = Vector3.new(0, -farm.RayLength, 0)
	local reasons: { string } = {}
	for _, candidate in candidates do
		local rayOrigin = Vector3.new(candidate.x, origin.Y + farm.RayStartHeight, candidate.z)
		local hit = workspace:Raycast(rayOrigin, rayDirection, rayParams)
		local probe: FarmSummon.Probe = {
			OriginFootY = footY,
			HitGround = hit ~= nil,
			GroundY = if hit ~= nil then hit.Position.Y else nil,
			NormalY = if hit ~= nil then hit.Normal.Y else nil,
			IsWater = hit ~= nil and hit.Material == Enum.Material.Water,
			Overlaps = 0, -- 앞 단계(지면)를 통과한 뒤에만 공간 질의로 채운다
		}
		local ok, reason = FarmSummon.evaluate(farm, probe)
		if ok and hit ~= nil then
			local groundY = hit.Position.Y
			local center = CFrame.new(candidate.x, groundY + box.Lift + box.Size.y / 2, candidate.z)
				* CFrame.Angles(0, math.rad(candidate.Yaw), 0)
			local overlaps = 0
			for _, part in workspace:GetPartBoundsInBox(center, boxSize, overlapParams) do
				if part.CanCollide then
					overlaps += 1
				end
			end
			probe.Overlaps = overlaps
			ok, reason = FarmSummon.evaluate(farm, probe)
		end
		table.insert(reasons, reason)
		if ok and hit ~= nil then
			local placement: Placement = {
				X = candidate.x,
				Z = candidate.z,
				GroundY = hit.Position.Y,
				Yaw = candidate.Yaw,
				Index = candidate.Index,
			}
			return placement, reasons
		end
	end
	return nil, reasons
end

return FarmPlacement
