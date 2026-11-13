--!nonstrict
local fs = require("@lune/fs")
local rb = require("@lune/roblox")
local serde = require("@lune/serde")
local process = require("@lune/process")
local rules = require("../../src/shared/Logic/Equipment")
local roster = require("../../src/shared/Data/EquipmentRoster")
local models = require("../../src/shared/Data/EquipmentModels")
local review = require("../../src/shared/DevTools/QualityReview")
local settings = require("../../src/shared/Config/EquipmentQuality")
local references = serde.decode("json", fs.readFile("tools/equipment/triangle-reference.json"))

local function hasImage(object, properties)
	for _, property in properties do
		local ok, value = pcall(function()
			return object[property]
		end)
		if ok and typeof(value) == "Content" and value.Uri ~= nil and value.Uri ~= "" then
			return true
		end
		if ok and type(value) == "string" and value ~= "" then
			return true
		end
	end
	return false
end

local function statsFor(model, reference)
	local counts = { Parts = 0, Visible = 0, Mesh = 0, Primitives = 0, Union = 0, FileMesh = 0 }
	local colors = {}
	local gray, texture, surface = true, false, false
	local triangles = 0
	local measured = true
	for _, item in model:GetDescendants() do
		if not item:IsA("BasePart") then
			continue
		end
		counts.Parts += 1
		if item.Transparency >= 1 then
			continue
		end
		counts.Visible += 1
		local color = item.Color
		local r, g, b = math.round(color.R * 255), math.round(color.G * 255), math.round(color.B * 255)
		colors[string.format("%d,%d,%d", r, g, b)] = true
		gray = gray and math.max(r, g, b) - math.min(r, g, b) <= settings.GrayChannelDelta
		local special = item:FindFirstChildOfClass("SpecialMesh")
		if item:IsA("MeshPart") then
			counts.Mesh += 1
			texture = texture or hasImage(item, { "TextureID", "TextureContent" })
			measured = false
		elseif item:IsA("PartOperation") then
			counts.Union += 1
			local ok, count = pcall(function()
				return item.TriangleCount
			end)
			if ok and type(count) == "number" and count > 0 then
				triangles += count
			else
				measured = false
			end
		elseif special and special.MeshType == rb.Enum.MeshType.FileMesh then
			counts.FileMesh += 1
			measured = false
		else
			counts.Primitives += 1
			if item:IsA("Part") and item.Shape == rb.Enum.PartType.Block and not special then
				triangles += 12
			else
				measured = false
			end
		end
		texture = texture or (special ~= nil and hasImage(special, { "TextureId" }))
		for _, child in item:GetChildren() do
			surface = surface or child:IsA("SurfaceAppearance")
			if child:IsA("Decal") then
				texture = texture or hasImage(child, { "Texture", "ColorMapContent" })
			end
		end
	end
	counts.Gray = gray and counts.Visible > 0
	counts.Texture = texture
	counts.Surface = surface
	counts.Colors = 0
	for _ in colors do
		counts.Colors += 1
	end
	counts.Triangles = if measured then triangles elseif reference then reference.Count else nil
	counts.TriangleSource = if measured then "Geometry" elseif reference then reference.Source else "Unavailable"
	return counts
end

local appearances = {}
for _, entry in roster do
	local model = rules.appearance(roster, entry, function(candidate)
		return models[candidate.Id] == true
	end)
	appearances[entry.Id] = model and model.Id
end

local rows, flags, categories = {}, {}, {}
for _, entry in review.queue(roster, appearances, {}) do
	local model = entry.Model
	local path = "assets/equipment/" .. model.Group .. "/" .. model.Id .. ".rbxm"
	local stats = statsFor(rb.deserializeModel(fs.readFile(path))[1], references[model.Id])
	local reasons = review.reasons(stats, settings)
	if #reasons > 0 then
		flags[model.Id] = reasons
	end
	local summary = categories[model.Group] or { Total = 0, Suspect = 0 }
	categories[model.Group] = summary
	summary.Total += 1
	if #reasons > 0 then
		summary.Suspect += 1
	end
	rows[model.Id] = stats
end

local groups = {
	{ "Rifle", "소총" },
	{ "Apc", "장갑차" },
	{ "Tank", "전차" },
	{ "Artillery", "자주포" },
	{ "Helicopter", "헬기" },
	{ "Launcher", "미사일 발사차량" },
	{ "Radar", "레이더 차량" },
	{ "Ship", "함선" },
	{ "Bomber", "폭격기" },
	{ "Fighter", "전투기" },
}
local lines = {
	"# 장비 외형 품질 점검",
	"",
	"현재 적용된 고유 외형을 실제 .rbxm에서 조사했다. 공유 외형은 한 줄로 묶었다.",
	"파트 수는 전체 BasePart 수다. 색과 형태 비율은 투명도가 1 미만인 파트로 집계한다. 회색은 모든 가시 파트의 RGB 채널 최대 차이가 "
		.. settings.GrayChannelDelta
		.. " 이하다. Union 내부 색이나 텍스처 픽셀 색은 이 방식으로 읽지 않는다.",
	"텍스처가 없고 모든 가시 파트가 회색이면 무색, 기본 도형 비율이 "
		.. settings.BlockFraction * 100
		.. "% 이상이면 블록 위주, 가시 파트 "
		.. settings.LowParts
		.. "개 미만이고 확인 가능한 삼각형 수가 "
		.. settings.LowTriangles
		.. " 미만이면 디테일 부족으로 표시한다.",
	"삼각형은 파일에서 읽은 CSG 값과 기본 블록 기하로 전부 계산할 수 있으면 기하값을 쓴다. 외부 메시 등으로 계산할 수 없는 경우 기존 가져오기 기록을 사용한다. 기록은 가져올 때의 값으로, 파트 정리 후 실제 수와 다를 수 있다. 팩 상한은 개별 함선 실측값이 아니다.",
	"",
	"| 종류 | 의심 | 고유 외형 |",
	"|---|---:|---:|",
}
local total, suspect = 0, 0
for _, group in groups do
	local summary = categories[group[1]] or { Total = 0, Suspect = 0 }
	table.insert(lines, string.format("| %s | %d | %d |", group[2], summary.Suspect, summary.Total))
	total += summary.Total
	suspect += summary.Suspect
end
table.insert(lines, string.format("| 합계 | %d | %d |", suspect, total))
table.insert(lines, "")
table.insert(
	lines,
	"| 모델 | 사용하는 장비 | 텍스처 / SurfaceAppearance | 색 수 / 회색 | MeshPart / 기본 / Union / 파일 메시 | 파트 전체 / 가시 | 삼각형 | 의심 사유 |"
)
table.insert(lines, "|---|---|---|---|---|---|---|---|")
local sources =
	{ Geometry = "기하", Import = "가져오기 기록", ImportLimit = "기록 상한", PackLimit = "팩 상한" }
local function yes(value)
	return if value then "있음" else "없음"
end
local function percent(value, count)
	return string.format("%.0f%%", value * 100 / math.max(1, count))
end
local config =
	{ "--!strict", "-- 자동 품질 검토 사유. lune run tools/equipment/auditQuality --write", "return {" }
for _, entry in review.queue(roster, appearances, flags) do
	local id = entry.Model.Id
	local stat = rows[id]
	local reasons = if #entry.Reasons > 0 then table.concat(entry.Reasons, ", ") else "—"
	table.insert(
		lines,
		string.format(
			"| %s · %s | %s | %s / %s | %d / %s | %s / %s / %s / %s | %d / %d | %s | %s |",
			id,
			entry.Model.Name,
			table.concat(entry.Uses, ", "),
			yes(stat.Texture),
			yes(stat.Surface),
			stat.Colors,
			if stat.Gray then "예" else "아니오",
			percent(stat.Mesh, stat.Visible),
			percent(stat.Primitives, stat.Visible),
			percent(stat.Union, stat.Visible),
			percent(stat.FileMesh, stat.Visible),
			stat.Parts,
			stat.Visible,
			if stat.Triangles
				then string.format("%d (%s)", stat.Triangles, sources[stat.TriangleSource])
				else "확인 불가",
			reasons
		)
	)
	if flags[id] then
		local quoted = {}
		for _, reason in flags[id] do
			table.insert(quoted, string.format("%q", reason))
		end
		table.insert(config, "\t" .. id .. " = { " .. table.concat(quoted, ", ") .. " },")
	end
end
table.insert(config, "}")
if table.find(process.args, "--write") then
	fs.writeFile("docs/EQUIPMENT_QUALITY.md", table.concat(lines, "\n") .. "\n")
	fs.writeFile("src/shared/DevTools/EquipmentQualityFlags.luau", table.concat(config, "\n") .. "\n")
end
print(string.format("%d개 중 의심 %d개", total, suspect))
