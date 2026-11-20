--!nonstrict
-- 상점 상세 정보 출력 도구(D-396). 상점·소환·차고·괴수 선택 화면이 보여 주는 항목 상세를 게임과 같은 순수 규칙(Logic/ItemDetail)으로 만들어 글자로 출력한다.
-- 사용:  lune run tools/shop/printDetails Mil_Tank_T1 Eq_Fighter_09 Bio_Sea_T1     항목 ID 마다 상세(구역·무장 묶음·줄)
--        lune run tools/shop/printDetails --all                                    모든 항목(상점·소환·차고·괴수 선택 전체)을 한 번에
--        lune run tools/shop/printDetails --sources Eq_Tank_05                     줄마다 원본 출처 필드(Source)와 원본 값(Raw)도 함께
-- 출력은 시험(tests/unit/shop)이 쓰는 환경(tests/support/ItemDetailData: 진짜 Config·데이터·규칙 함수)에서 만든다. 손으로 쓴 값이 없다.
local process = require("@lune/process")
local framework = require("../../tests/framework")
local ItemDetailData = require("../../tests/support/ItemDetailData")

local t = framework.newContext()
local data = ItemDetailData.new(t)

local all = false
local sources = false
local ids = {}
for _, argument in process.args do
	if argument == "--all" then
		all = true
	elseif argument == "--sources" then
		sources = true
	else
		table.insert(ids, argument)
	end
end

local function show(kind, id)
	local detail = data.Detail(kind, id)
	if detail == nil then
		print("(알 수 없는 항목) " .. id)
		return
	end
	print(data.Logic.toText(data.Env, detail))
	if sources then
		for _, line in detail.Lines do
			print(
				string.format(
					"    · %-22s 원본 %s%s  ← %s",
					line.Key .. (if line.WeaponId then "/" .. line.WeaponId else ""),
					tostring(line.Raw),
					if line.Derived then "(계산)" else "",
					line.Source
				)
			)
		end
	end
	print("")
end

if all then
	local count = 0
	for _, entry in data.Ids() do
		show(entry.Kind, entry.Id)
		count += 1
	end
	print("항목 " .. count .. "개")
elseif #ids > 0 then
	for _, id in ids do
		show(nil, id)
	end
else
	print("사용: lune run tools/shop/printDetails <항목ID ...> | --all [--sources]")
	process.exit(2)
end
