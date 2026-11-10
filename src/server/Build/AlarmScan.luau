--!strict
-- [Roblox · 서버] AlarmScan: 경보 점검 한 틱의 입력 만들기 — 살아 있는 캐릭터를 후보(직전·현재 위치 선분)로 바꾸고 후보 경계를 임시 격자(SpatialGrid)에 넣어 장치 질의를 돕는다.
-- 계약: docs/stages/stage-10b.md §3.7 경보 점검, 결정 D-271·D-272. Services 폴더 밖이라 서비스로 자동 로드되지 않는다(BuildService 가 읽어 쓴다).
-- 규칙(선분 판정·쿨다운·첫 후보 한 건·후보 종류·순간이동)은 순수 모듈 Logic/AlarmTrigger 가 한다. 여기서는 Roblox 사실(캐릭터 루트·Humanoid·Tag.Monster·Attr.MonsterFlying·진영)을 순수 입력으로 바꾸기만 한다.
-- 직전 위치 표(Last)는 호출자(BuildService)가 가진다. collect 가 이번 점검의 위치로 갱신한다(죽었거나 진영이 없는 플레이어는 지운다 — 다시 태어나면 선분을 잇지 않는다).
-- 비용: 후보 캐릭터 수만큼 한 번씩(최대 접속자 수). 장치 쪽 질의는 AlarmTrigger.scan 이 장치마다 한 번(전수 비교 금지).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Names = require(Shared:WaitForChild("Names"))
local Logic = Shared:WaitForChild("Logic")
local AlarmTrigger = require(Logic:WaitForChild("AlarmTrigger"))
local SpatialGrid = require(Logic:WaitForChild("SpatialGrid"))

local AlarmScan = {}

local ROOT_PART = "HumanoidRootPart"

export type Input = {
	Players: { Player },
	FactionOf: (Player) -> string?,
	Last: { [Player]: Vector3 }, -- 직전 점검 위치(갱신된다)
	Alarm: any, -- Config.Build.Alarm
	CellSize: number, -- 임시 격자 칸 크기(Config.Build.Place.GridCellSize)
	WantCandidates: boolean, -- false 면 직전 위치만 갱신한다(장치가 없을 때)
}
export type Scan = {
	Candidates: { [string]: AlarmTrigger.Candidate },
	Players: { [string]: Player }, -- 후보 Key → 플레이어(설치자·클랜 제외 판정, Alarmed 신호용)
	Count: number,
	Query: (minX: number, minZ: number, maxX: number, maxZ: number) -> { string },
}

local function rootOf(character: Model): BasePart?
	local root = character:FindFirstChild(ROOT_PART)
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return character.PrimaryPart
end

local function vec(position: Vector3): AlarmTrigger.Vec3
	return { x = position.X, y = position.Y, z = position.Z }
end

function AlarmScan.collect(input: Input): Scan
	local grid = SpatialGrid.new(input.CellSize)
	local scan: Scan = {
		Candidates = {},
		Players = {},
		Count = 0,
		Query = function(minX: number, minZ: number, maxX: number, maxZ: number): { string }
			return SpatialGrid.queryBox(grid, minX, minZ, maxX, maxZ)
		end,
	}
	local last = input.Last
	local alarm = input.Alarm
	for _, player in input.Players do
		local character = player.Character
		local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
		local root = if character ~= nil then rootOf(character) else nil
		local faction = input.FactionOf(player)
		if character == nil or humanoid == nil or humanoid.Health <= 0 or root == nil or faction == nil then
			last[player] = nil
			continue
		end
		local position = root.Position
		local previous = last[player]
		last[player] = position
		if not input.WantCandidates then
			continue
		end
		local isMonster = CollectionService:HasTag(character, Names.Tag.Monster)
		local isFlying = character:GetAttribute(Names.Attr.MonsterFlying) == true
		local class = AlarmTrigger.candidateClass(isMonster, isFlying, alarm.IgnoreFlyingMonsters == true)
		if class == nil then
			continue -- 비행 중인 괴수는 땅 장치를 밟을 수 없다
		end
		local body = alarm.Candidates[class]
		local to = vec(position)
		local from = to
		if previous ~= nil then
			local candidateFrom = vec(previous)
			if not AlarmTrigger.teleported(candidateFrom, to, alarm.TeleportDistance) then
				from = candidateFrom
			end
		end
		local key = tostring(player.UserId)
		local candidate: AlarmTrigger.Candidate = {
			Key = key,
			From = from,
			To = to,
			Radius = body.Radius,
			ReachAbove = body.ReachAbove,
			ReachBelow = body.ReachBelow,
		}
		local bounds = AlarmTrigger.candidateBounds(candidate)
		SpatialGrid.insert(grid, key, bounds.MinX, bounds.MinZ, bounds.MaxX, bounds.MaxZ)
		scan.Candidates[key] = candidate
		scan.Players[key] = player
		scan.Count += 1
	end
	return scan
end

return AlarmScan
