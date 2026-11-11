--!strict
-- [도구 도우미 · 순수] docs/PERF_REPORT.md 를 다시 쓸 때 5절(Studio 실측 붙여넣기)의 사용자가 붙여 넣은 내용을 보존한다.
-- PerfBudget.renderMarkdown 이 PASTE_BEGIN/PASTE_END 표지 사이에 빈 양식을 두고, 이미 있는 파일에 같은 표지가 있으면 그 사이 내용을 새 문서에 그대로 옮긴다.

local Preserve = {}

local function findPlain(text: string, needle: string, init: number): (number?, number?)
	return string.find(text, needle, init, true)
end

-- 문서에서 표지 사이(표지 자신 포함)의 구간을 돌려준다. 표지가 없거나 순서가 틀리면 nil.
local function pasteSpan(text: string, beginMark: string, endMark: string): (number?, number?)
	local beginStart = findPlain(text, beginMark, 1)
	if beginStart == nil then
		return nil, nil
	end
	local _endStart, endStop = findPlain(text, endMark, beginStart + #beginMark)
	if endStop == nil then
		return nil, nil
	end
	return beginStart, endStop
end

-- newText 의 붙여넣기 구간을 oldText 의 것으로 바꾼 문서를 돌려준다. 어느 쪽에든 표지가 없으면 newText 그대로.
function Preserve.merge(oldText: string?, newText: string, beginMark: string, endMark: string): string
	if oldText == nil then
		return newText
	end
	local oldStart, oldStop = pasteSpan(oldText, beginMark, endMark)
	local newStart, newStop = pasteSpan(newText, beginMark, endMark)
	if oldStart == nil or oldStop == nil or newStart == nil or newStop == nil then
		return newText
	end
	return string.sub(newText, 1, newStart - 1)
		.. string.sub(oldText, oldStart, oldStop)
		.. string.sub(newText, newStop + 1)
end

return Preserve
