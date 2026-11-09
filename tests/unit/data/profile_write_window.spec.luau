--!nonstrict
-- 정적 규칙 스펙(소스 텍스트 검사). 계약: docs/stages/stage-2a.md §3.9, §8, §9.2 "정적 규칙" (D-030)
--   1. "프로필은 DataService.mutate 로만 바꾼다": DataService 밖의 서비스는 profile.필드 = … / profile.필드 += … / table.insert(profile…) 같은
--      직접 변경을 하지 않는다(변경 창구 밖의 쓰기는 저장 표시(dirty)·시그널·복구가 빠져서 데이터가 조용히 사라진다).
--   2. "DataStore 는 DataService 만 부른다": 세션 잠금·재시도·종료 저장 규칙이 한 곳에만 있어야 데이터가 덮어써지지 않는다.
--   3. "서비스·컨트롤러의 Init 에는 대기 호출이 없다": Init 이 멈추면 부팅 전체가 멈춘다(대기는 Start 에서).
-- 검사기가 실제로 잡는지는 가짜 소스(잡아야 하는 줄 / 잡으면 안 되는 줄)로 먼저 확인한다 — 검사기가 고장 나서 아무것도 못 잡는 상태를 막으려는 것이다.
-- 한계: 별칭(local unlocked = profile.Unlocked; unlocked[id] = true)을 통한 변경은 텍스트로 알 수 없다(리뷰·시뮬레이션 스펙이 맡는다).
return function(t)
	local expect = t.expect

	local SERVICES_DIR = "src/server/Services"
	local CONTROLLERS_DIR = "src/client/Controllers"
	local SOURCE_ROOT = "src"
	local DATA_SERVICE_FILE = "DataService.luau"
	-- DataStore 를 직접 부를 수 있는 파일. 2b(클랜)가 클랜 저장소를 만들 때 이 목록에 그 서비스를 추가한다(같은 세션 잠금 규약을 쓸 것).
	local DATASTORE_OWNERS = { [DATA_SERVICE_FILE] = true }
	local STORE_FACTORY_TOKENS = { "DataStoreService", "GetDataStore", "GetGlobalDataStore", "GetOrderedDataStore" }
	local STORE_CALL_TOKENS = { "UpdateAsync", "SetAsync", "IncrementAsync", "RemoveAsync", "GetAsync" }
	local TABLE_MUTATORS = { insert = true, remove = true, clear = true, sort = true, move = true }

	----------------------------------------------------------------------
	-- 소스 정리: 주석을 지우고(문자열은 선택) 줄 수는 그대로 둔다
	----------------------------------------------------------------------
	local function stripLine(line, keepStrings)
		local out = {}
		local index, length = 1, #line
		while index <= length do
			local char = string.sub(line, index, index)
			if char == '"' or char == "'" then
				local close = index + 1
				while close <= length do
					local inner = string.sub(line, close, close)
					if inner == "\\" then
						close += 2
					elseif inner == char then
						break
					else
						close += 1
					end
				end
				if keepStrings then
					table.insert(out, string.sub(line, index, close))
				else
					table.insert(out, '""')
				end
				index = close + 1
			elseif string.sub(line, index, index + 1) == "--" then
				break
			else
				table.insert(out, char)
				index += 1
			end
		end
		return table.concat(out)
	end

	local function cleanLines(source, keepStrings)
		local lines = {}
		for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
			table.insert(lines, stripLine(line, keepStrings))
		end
		return lines
	end

	----------------------------------------------------------------------
	-- 검사기 1: 프로필 직접 변경
	----------------------------------------------------------------------
	local WORD_PROFILE = "%f[%w_][Pp]rofile%f[^%w_]"

	local function isAssignment(rest)
		return string.find(rest, "^%s*=[^=]") ~= nil
			or string.find(rest, "^%s*=$") ~= nil
			or string.find(rest, "^%s*[%+%-%*/%%%^]=") ~= nil
			or string.find(rest, "^%s*//=") ~= nil
			or string.find(rest, "^%s*%.%.=") ~= nil
	end

	-- 한 줄(주석·문자열 정리 끝난 것)에서 프로필을 직접 바꾸는 곳을 찾는다. 찾았으면 이유 문자열, 없으면 nil.
	local function profileWriteIn(line)
		local init = 1
		while true do
			local first, last = string.find(line, WORD_PROFILE, init)
			if first == nil then
				break
			end
			-- 접근 사슬(.필드 / [키])을 따라가서 대입 연산자가 오는지 본다
			local position = last + 1
			local chain = 0
			while true do
				local from, to = string.find(line, "^%s*%.%s*[%w_]+", position)
				if from == nil then
					from, to = string.find(line, "^%s*%b[]", position)
				end
				if from == nil then
					break
				end
				position = to + 1
				chain += 1
			end
			if chain > 0 and isAssignment(string.sub(line, position)) then
				return "필드 대입"
			end
			init = last + 1
		end
		-- table.insert(profile.목록, …) 처럼 첫 인자가 프로필인 변경 함수 / rawset(profile, …)
		for name, firstArg in string.gmatch(line, "table%.(%a+)%(%s*([^,%)]*)") do
			if TABLE_MUTATORS[name] and string.find(firstArg, WORD_PROFILE) ~= nil then
				return "table." .. name
			end
		end
		local rawArg = string.match(line, "rawset%(%s*([^,%)]*)")
		if rawArg ~= nil and string.find(rawArg, WORD_PROFILE) ~= nil then
			return "rawset"
		end
		return nil
	end

	local function findProfileWrites(source)
		local hits = {}
		for number, line in cleanLines(source, false) do
			local reason = profileWriteIn(line)
			if reason ~= nil then
				local trimmed = string.gsub(line, "^%s+", "")
				table.insert(hits, string.format("%d줄 (%s): %s", number, reason, trimmed))
			end
		end
		return hits
	end

	----------------------------------------------------------------------
	-- 검사기 2: DataStore 직접 사용
	----------------------------------------------------------------------
	local function findStoreUses(source, tokens)
		local hits = {}
		for number, line in cleanLines(source, true) do -- 문자열도 본다: game:GetService("DataStoreService")
			for _, token in tokens do
				if string.find(line, token, 1, true) ~= nil then
					table.insert(hits, string.format("%d줄 (%s)", number, token))
					break
				end
			end
		end
		return hits
	end

	----------------------------------------------------------------------
	-- 검사기 3: Init 안의 대기 호출(Init 이 직접 실행하는 줄만. 이벤트 핸들러 같은 안쪽 함수의 본문은 Init 이 기다리는 것이 아니다)
	----------------------------------------------------------------------
	local WAIT_PATTERNS = {
		{ "task%.wait", "task.wait" },
		{ "%f[%w_]wait%s*%(", "wait()" },
		{ ":%s*Wait%s*%(", ":Wait()" },
		{ "WaitForChild", "WaitForChild" },
		{ "Async%s*%(", "…Async() (yield)" },
		{ "[Ii]nvokeServer", "InvokeServer (yield)" },
	}
	-- 클라이언트에서 Net.event/func/onClientEvent 는 서버가 리모트를 만들 때까지 WaitForChild 로 기다린다
	local CLIENT_NET_PATTERN =
		{ "%f[%w_]Net%s*%.%s*[%a]+", "Net.* (클라이언트에서는 리모트가 나타날 때까지 대기)" }

	local function updateBlockStack(stack, line, state)
		local isFirstWord = true
		local previousWord = nil
		for word in string.gmatch(line, "[%a_][%w_]*") do
			if word == "function" then
				table.insert(stack, "function")
			elseif word == "if" then
				-- 줄 첫머리의 if 만 블록이다(값 자리의 if … then … else … 는 end 가 없다)
				if isFirstWord or previousWord == "else" then
					table.insert(stack, "block")
				end
			elseif word == "repeat" then
				table.insert(stack, "block")
			elseif word == "for" or word == "while" then
				table.insert(stack, "block")
				state.pendingDo = true
			elseif word == "do" then
				if state.pendingDo then
					state.pendingDo = false
				else
					table.insert(stack, "block")
				end
			elseif word == "end" or word == "until" then
				table.remove(stack)
			end
			isFirstWord = false
			previousWord = word
		end
	end

	local function insideFunction(stack)
		return table.find(stack, "function") ~= nil
	end

	-- 소스에서 "function 무엇.Init(…)" 의 본문을 찾아 Init 이 직접 실행하는 줄의 대기 호출을 돌려준다. 반환: (찾은 목록, Init 본문을 찾았는가)
	local function findInitWaits(source, isClient)
		local hits = {}
		local foundInit = false
		local inInit = false
		local stack, state = {}, { pendingDo = false }
		for number, line in cleanLines(source, false) do
			if not inInit then
				if string.find(line, "^function%s+[%w_]+%.Init%s*%(") ~= nil then
					inInit = true
					foundInit = true
					stack, state = {}, { pendingDo = false }
				end
			elseif string.find(line, "^end%f[^%w_]") ~= nil and #stack == 0 then
				inInit = false
			else
				if not insideFunction(stack) then
					-- 같은 줄에서 안쪽 함수가 시작되면 그 앞부분만 본다
					local visible = line
					local functionAt = string.find(line, "%f[%w_]function%f[^%w_]")
					if functionAt ~= nil then
						visible = string.sub(line, 1, functionAt - 1)
					end
					local patterns = table.clone(WAIT_PATTERNS)
					if isClient then
						table.insert(patterns, CLIENT_NET_PATTERN)
					end
					for _, entry in patterns do
						if string.find(visible, entry[1]) ~= nil then
							table.insert(hits, string.format("%d줄 (%s)", number, entry[2]))
							break
						end
					end
				end
				updateBlockStack(stack, line, state)
			end
		end
		return hits, foundInit
	end

	----------------------------------------------------------------------
	-- 파일 도우미
	----------------------------------------------------------------------
	local function baseName(path)
		return string.match(path, "([^/]+)$")
	end

	local function filesOf(dir)
		return t.listFiles(dir, ".luau")
	end

	----------------------------------------------------------------------
	-- 검사기 자체 시험(고장 난 검사기가 통과를 보장하지 않게)
	----------------------------------------------------------------------
	t.describe("검사기: 프로필 직접 변경", function()
		local MUST_CATCH = {
			"profile.Points = 5",
			"\tprofile.Unlocked[itemId] = true",
			"profile.Stats.Sessions += 1",
			"profile.Points -= price",
			"profile.MonsterUpgrades[monsterId][upgradeId] = level",
			"record.Profile.Points = 3",
			"profile .Points= 3",
			"table.insert(profile.Recovered, value)",
			"table.remove(profile.List)",
			"table.clear(profile.Unlocked)",
			"rawset(profile, 'Points', 1)",
			"profile.Name ..= suffix",
		}
		local MUST_IGNORE = {
			"if profile.Points == 5 then",
			"if profile.Points >= price then",
			"if profile.Points ~= nil then",
			"local points = profile.Points",
			"return profile.Unlocked[itemId] == true",
			"-- profile.Points = 5",
			"local x = 1 -- profile.Points = 5",
			'Log.info("Shop", "profile.Points = 5")',
			"local profileCount = 0\nprofileCount = 3",
			"ProfileSchema.creditPoints(profile, 5, maxBalance)",
			"table.insert(list, profile.Points)",
			"local copy = table.clone(profile)",
			"local n = #profile.Recovered",
		}

		t.test("프로필 필드를 직접 바꾸는 줄을 잡는다", function()
			for _, source in MUST_CATCH do
				if #findProfileWrites(source) ~= 1 then
					error("잡아야 하는데 못 잡았다: " .. source)
				end
			end
		end)

		t.test("읽기·비교·주석·문자열·Schema 함수 호출은 잡지 않는다", function()
			for _, source in MUST_IGNORE do
				local hits = findProfileWrites(source)
				if #hits ~= 0 then
					error("잡으면 안 되는데 잡았다: " .. source .. " → " .. hits[1])
				end
			end
		end)
	end)

	t.describe("검사기: DataStore 직접 사용", function()
		t.test(
			'game:GetService("DataStoreService") 처럼 문자열 안의 이름도 잡고 주석은 잡지 않는다',
			function()
				expect(#findStoreUses('local s = game:GetService("DataStoreService")', STORE_FACTORY_TOKENS)).toBe(1)
				expect(#findStoreUses("store:UpdateAsync(key, fn)", STORE_CALL_TOKENS)).toBe(1)
				expect(#findStoreUses("-- DataStoreService 는 DataService 만 쓴다", STORE_FACTORY_TOKENS)).toBe(0)
				expect(#findStoreUses("local ok = pcall(save)", STORE_CALL_TOKENS)).toBe(0)
			end
		)
	end)

	t.describe("검사기: Init 의 대기 호출", function()
		local function initOf(body, header)
			return (header or "function Service.Init(ctx)") .. "\n" .. body .. "\nend\n"
		end

		t.test("Init 이 직접 실행하는 대기 호출을 잡는다", function()
			for _, line in
				{
					"\ttask.wait(1)",
					"\tlocal gui = player:WaitForChild('PlayerGui')",
					"\tRunService.Heartbeat:Wait()",
					"\twait(0.5)",
					"\tlocal info = MarketplaceService:GetProductInfoAsync(id)",
					"\tNet.invokeServer('x')",
				}
			do
				local hits = findInitWaits(initOf(line), false)
				if #hits ~= 1 then
					error("잡아야 하는데 못 잡았다: " .. line)
				end
			end
			expect(#findInitWaits(initOf("\tlocal e = Net.event('x')"), true)).toBe(1) -- 클라이언트의 Net.* 는 대기
			expect(#findInitWaits(initOf("\tlocal e = Net.event('x')"), false)).toBe(0) -- 서버의 Net.event 는 리모트를 만든다
		end)

		t.test("안쪽 함수(이벤트 핸들러 등)의 본문·주석·문자열은 잡지 않는다", function()
			local body = table.concat({
				"\t-- task.wait(1) 은 Start 에서 한다",
				'\tlocal text = "WaitForChild"',
				"\tbutton.Activated:Connect(function()",
				"\t\tlocal ok = Net.invokeServer('x')",
				"\t\ttask.wait(1)",
				"\tend)",
				"\tlocal function later()",
				"\t\tgui:WaitForChild('x')",
				"\tend",
				"\tfor _, name in names do",
				"\t\tservice.Ready:Connect(function()",
				"\t\t\ttask.wait(1)",
				"\t\tend)",
				"\tend",
			}, "\n")
			expect(#findInitWaits(initOf(body), true)).toBe(0)
		end)

		t.test("안쪽 함수가 끝난 뒤의 줄은 다시 본다", function()
			local body = table.concat({
				"\tbutton.Activated:Connect(function()",
				"\t\tif ready then",
				"\t\t\tdoIt()",
				"\t\tend",
				"\tend)",
				"\ttask.wait(1)",
			}, "\n")
			expect(#findInitWaits(initOf(body), false)).toBe(1)
		end)

		t.test("Init 이 아닌 함수의 대기는 잡지 않는다", function()
			local source = "function Service.Start(ctx)\n\ttask.wait(1)\nend\n"
			local hits, foundInit = findInitWaits(source, false)
			expect(#hits).toBe(0)
			expect(foundInit).toBe(false)
		end)
	end)

	----------------------------------------------------------------------
	-- 실제 소스 검사
	----------------------------------------------------------------------
	t.describe("서비스 소스", function()
		local serviceFiles = filesOf(SERVICES_DIR)

		t.test(
			"검사 대상 서비스 파일이 있다(경로가 틀려서 빈 검사가 통과하는 것을 막는다)",
			function()
				expect(#serviceFiles >= 5).toBe(true)
				expect(table.find(serviceFiles, SERVICES_DIR .. "/" .. DATA_SERVICE_FILE)).never.toBeNil()
			end
		)

		t.test(
			"DataService 밖의 서비스는 프로필 필드를 직접 대입하지 않는다(변경은 DataService.mutate 의 fn 안에서)",
			function()
				local problems = {}
				for _, path in serviceFiles do
					if baseName(path) ~= DATA_SERVICE_FILE then
						for _, hit in findProfileWrites(t.readFile(path)) do
							table.insert(problems, path .. " " .. hit)
						end
					end
				end
				if #problems > 0 then
					error(
						"프로필을 mutate 밖에서 직접 바꾸는 코드:\n  " .. table.concat(problems, "\n  ")
					)
				end
			end
		)

		t.test("DataService 만 DataStore 를 부른다(서비스 파일)", function()
			local problems = {}
			local tokens = table.clone(STORE_FACTORY_TOKENS)
			table.move(STORE_CALL_TOKENS, 1, #STORE_CALL_TOKENS, #tokens + 1, tokens)
			for _, path in serviceFiles do
				if not DATASTORE_OWNERS[baseName(path)] then
					for _, hit in findStoreUses(t.readFile(path), tokens) do
						table.insert(problems, path .. " " .. hit)
					end
				end
			end
			if #problems > 0 then
				error(
					"DataService 가 아닌 서비스가 DataStore 를 부른다:\n  " .. table.concat(problems, "\n  ")
				)
			end
		end)

		t.test(
			"DataStoreService 는 src 전체에서 DataService 소스에만 나온다(공용·클라이언트·진입점 포함)",
			function()
				local problems = {}
				local owners = 0
				for _, path in filesOf(SOURCE_ROOT) do
					local hits = findStoreUses(t.readFile(path), STORE_FACTORY_TOKENS)
					if DATASTORE_OWNERS[baseName(path)] then
						owners += if #hits > 0 then 1 else 0
					else
						for _, hit in hits do
							table.insert(problems, path .. " " .. hit)
						end
					end
				end
				if #problems > 0 then
					error(
						"DataStore 를 만드는 코드가 DataService 밖에 있다:\n  "
							.. table.concat(problems, "\n  ")
					)
				end
				-- 양성 대조: DataService 에서는 실제로 찾아낸다(검사기가 실제 소스에서 눈이 멀지 않았다는 증거)
				expect(owners >= 1).toBe(true)
			end
		)

		t.test(
			"DataService 는 DataStore 를 직접 만들고(양성 대조) 프로필을 로드 직후 한 곳에서만 직접 고친다",
			function()
				local source = t.readFile(SERVICES_DIR .. "/" .. DATA_SERVICE_FILE)
				expect(#findStoreUses(source, { "GetDataStore" })).toBeGreaterThan(0)
				local writes = findProfileWrites(source)
				-- 로드 직후 접속 횟수·마지막 접속 시각 갱신(adoptProfile) — 아직 아무도 이 프로필을 볼 수 없는 구간이다. 늘어나면 의도한 변경인지 확인할 것.
				expect(#writes >= 1).toBe(true)
				expect(#writes <= 4).toBe(true)
			end
		)
	end)

	t.describe("Init 에는 대기 호출이 없다", function()
		local function checkDir(dir, isClient)
			local problems = {}
			local initCount = 0
			for _, path in filesOf(dir) do
				local hits, foundInit = findInitWaits(t.readFile(path), isClient)
				if foundInit then
					initCount += 1
				end
				for _, hit in hits do
					table.insert(problems, path .. " Init " .. hit)
				end
			end
			if #problems > 0 then
				error("Init 에서 대기한다(대기는 Start 에서):\n  " .. table.concat(problems, "\n  "))
			end
			expect(initCount >= 2).toBe(true) -- 양성 대조: Init 본문을 실제로 찾았다
		end

		t.test("서버 서비스", function()
			checkDir(SERVICES_DIR, false)
		end)

		t.test("클라이언트 컨트롤러(Net.* 도 Start 에서)", function()
			checkDir(CONTROLLERS_DIR, true)
		end)
	end)
end
