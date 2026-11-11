--!strict
-- [도구 도우미 · 순수] Assets 표(에셋 ID → Spec)에서 PerfBudget 이 쓰는 파트 수를 센다. 몸체(Body) 1개 + Parts 의 Kind 가 Part·Seat·VehicleSeat 인 항목(Attachment 는 파트가 아니다).

local AssetParts = {}

local COUNTED_KINDS: { [string]: boolean } = { Part = true, Seat = true, VehicleSeat = true } -- 구조적 상수: 파트로 세는 Kind

-- 에셋 Spec 한 개의 파트 수
function AssetParts.partsOf(spec: any): number
	local count = 1
	if type(spec) == "table" and type(spec.Parts) == "table" then
		for _, part in spec.Parts do
			if type(part) == "table" and COUNTED_KINDS[part.Kind] then
				count += 1
			end
		end
	end
	return count
end

-- { [에셋 ID] = Spec } 중 가장 큰 파트 수
function AssetParts.maxParts(assets: { [string]: any }): number
	local best = 1
	for _, spec in assets do
		best = math.max(best, AssetParts.partsOf(spec))
	end
	return best
end

-- 건설물 종류(Data/BuildKinds.Info 의 AssetId)별 파트 수
function AssetParts.byBuildKind(kinds: { [string]: any }, assets: { [string]: any }): { [string]: number }
	local out: { [string]: number } = {}
	for kind, info in kinds do
		out[kind] = AssetParts.partsOf(assets[info.AssetId])
	end
	return out
end

return AssetParts
