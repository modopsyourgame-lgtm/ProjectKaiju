--!strict
-- [Roblox · 서버] PlacementProbe: 건설물 설치 점검에 쓰는 공간 자료(지면 Raycast · 맵 정적 장애물 상자 · 금지 반경 자료 · 벽 끼임 캐릭터 수). 계약: docs/stages/stage-10b.md §3.7 ③④, 결정 D-270.
-- Services 폴더 밖이라 서비스로 자동 로드되지 않는다(BuildService 가 읽어 쓴다 — 서비스 ↔ 자기 도우미라서 require 해도 된다. FarmPlacement 와 같은 규약).
-- 규칙(검사 순서·겹침·금지 반경·벽 끼임 거리)은 순수 모듈 Logic/BuildPlacement 가 한다. 여기서는 Roblox 공간 질의(Raycast)와 맵 계획 읽기를 순수 규칙의 입력 모양(Box·Probe)으로 바꾸기만 한다.
-- 질의 비용: 설치 1회당 아래로 Raycast 1회 + (지면 검사를 통과했을 때만) 서비스가 격자 질의 2회. 맵 계획 읽기는 맵이 준비될 때 한 번이다(수천 건물 상자를 설치 때마다 만들지 않는다).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local BuildPlacement = require(Shared:WaitForChild("Logic"):WaitForChild("BuildPlacement"))

local PlacementProbe = {}

-- 지면 Raycast 결과(BuildPlacement.Probe 의 앞 부분). IsWater = 맞은 재질이 물인가
export type Ground = { HitGround: boolean, GroundY: number?, NormalY: number?, IsWater: boolean }
-- 정적 장애물: 격자 키 + 상자. 키는 맵 건물("M:<Id>")·기지 구조물("S:<Id>")로 서로·건설물 Id("B<번호>")와 겹치지 않는다.
export type Obstacle = { Key: string, Box: BuildPlacement.Box }
export type Point = { x: number, z: number }
export type StaticData = {
	Obstacles: { Obstacle },
	Bases: { BuildPlacement.Box }, -- 기지 영역(Footprint 직사각형). 금지 반경 판정용(MinY·MaxY 는 쓰지 않는다)
	Points: { Point }, -- 스폰 점(계획 Spawn 의 모든 진영·차량 점)
}

local WATER_MATERIAL = Enum.Material.Water

local function isFinite(value: any): boolean
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 설치 지점 (x, z) 위에서 아래로 쏘는 지면 Raycast. rootY = 설치자 루트 높이(시작점 = rootY + RayStartHeight).
-- 제외: Workspace.PlayerBuilds(다른 건설물 위에 올라서지 않는다)·Workspace.Vehicles·모든 캐릭터(characters). 물은 무시하지 않는다(물 위는 Water 로 거절하려면 읽어야 한다).
function PlacementProbe.ground(place: any, x: number, z: number, rootY: number, characters: { Instance }): Ground
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude: { Instance } = {}
	local builds = workspace:FindFirstChild(Names.Folder.PlayerBuilds)
	if builds ~= nil then
		table.insert(exclude, builds)
	end
	local vehicles = workspace:FindFirstChild(Names.Folder.Vehicles)
	if vehicles ~= nil then
		table.insert(exclude, vehicles)
	end
	for _, character in characters do
		table.insert(exclude, character)
	end
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = false
	local origin = Vector3.new(x, rootY + place.RayStartHeight, z)
	local hit = workspace:Raycast(origin, Vector3.new(0, -place.RayLength, 0), params)
	if hit == nil then
		return { HitGround = false, GroundY = nil, NormalY = nil, IsWater = false }
	end
	return {
		HitGround = true,
		GroundY = hit.Position.Y,
		NormalY = hit.Normal.Y,
		IsWater = hit.Material == WATER_MATERIAL,
	}
end

-- 맵 계획 → 겹침 장애물 상자(건물 + 기지 구조물)·기지 금지 영역·스폰 점. 건물·구조물은 **자기 중심 자리의 지면**(groundYAt(x, z) = MapService.getGroundYAt)에서 자기 높이까지 선다
-- (D-377 2단계: 도시·기지·마을은 높이가 다른 평탄지라 모든 건물이 한 지면 높이에 서지 않는다. 상자 높이 구간이 틀리면 높은 평탄지의 건물과 겹치는 설치가 통과한다).
-- 모양이 어긋난 항목은 건너뛴다(계획은 깊게 얼어 있고 3a 가 검증하지만, 연결부는 닫는 쪽으로 실패한다). groundYAt 가 유한한 수를 주지 않는 자리의 항목도 건너뛴다.
function PlacementProbe.collectStatic(plan: any, groundYAt: (x: number, z: number) -> number): StaticData
	local data: StaticData = { Obstacles = {}, Bases = {}, Points = {} }
	if type(plan) ~= "table" then
		return data
	end

	local function addObstacle(prefix: string, id: any, center: any, yaw: any, w: any, d: any, height: any)
		if
			type(id) ~= "string"
			or type(center) ~= "table"
			or not isFinite(center.x)
			or not isFinite(center.z)
			or not isFinite(w)
			or not isFinite(d)
			or not isFinite(height)
		then
			return
		end
		local groundY = groundYAt(center.x, center.z)
		if not isFinite(groundY) then
			return
		end
		table.insert(data.Obstacles, {
			Key = prefix .. id,
			Box = {
				Id = prefix .. id,
				X = center.x,
				Z = center.z,
				Yaw = if isFinite(yaw) then yaw else 0,
				W = w,
				D = d,
				MinY = groundY,
				MaxY = groundY + height,
			},
		})
	end

	for _, building in plan.Buildings or {} do
		if type(building) == "table" and type(building.Size) == "table" then
			addObstacle(
				"M:",
				building.Id,
				building.Center,
				building.Yaw,
				building.Size.w,
				building.Size.d,
				building.Height
			)
		end
	end
	for _, base in plan.Bases or {} do
		if type(base) ~= "table" then
			continue
		end
		local footprint = base.Footprint
		local center = base.Center
		if
			type(footprint) == "table"
			and type(center) == "table"
			and isFinite(center.x)
			and isFinite(center.z)
			and isFinite(footprint.w)
			and isFinite(footprint.d)
		then
			local groundY = groundYAt(center.x, center.z)
			table.insert(data.Bases, {
				Id = if type(base.Id) == "string" then base.Id else "",
				X = center.x,
				Z = center.z,
				Yaw = if isFinite(base.Yaw) then base.Yaw else 0,
				W = footprint.w,
				D = footprint.d,
				MinY = groundY,
				MaxY = groundY,
			})
		end
		for _, structure in base.Structures or {} do
			if type(structure) == "table" and type(structure.Size) == "table" then
				addObstacle(
					"S:",
					structure.Id,
					structure.Center,
					structure.Yaw,
					structure.Size.w,
					structure.Size.d,
					structure.Size.h
				)
			end
		end
	end
	-- 스폰 점: 계획 Spawn 의 모든 목록(군·민간·괴수·차량)이 금지 점이다(D-270)
	if type(plan.Spawn) == "table" then
		for _, list in plan.Spawn do
			if type(list) ~= "table" then
				continue
			end
			for _, point in list do
				if type(point) == "table" and isFinite(point.x) and isFinite(point.z) then
					table.insert(data.Points, { x = point.x, z = point.z })
				end
			end
		end
	end
	return data
end

-- 벽 끼임 점검: box 까지의 수평 거리가 clearance 이하인 캐릭터 루트 위치의 수(0 이면 비어 있다)
function PlacementProbe.countCharactersWithin(box: BuildPlacement.Box, clearance: number, roots: { Vector3 }): number
	local count = 0
	for _, position in roots do
		if BuildPlacement.distanceToBox(box, position.X, position.Z) <= clearance then
			count += 1
		end
	end
	return count
end

return PlacementProbe
