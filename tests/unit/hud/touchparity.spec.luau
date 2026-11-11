--!nonstrict
-- 12-나 PC 조작 ↔ 터치 대응 정적 점검 Logic/TouchParity(순수, 가짜 표·가짜 소스로). 계약: docs/stages/stage-12-13.md §3.3, 결정 D-307.
-- 사양 문장: "모바일 터치 조작(이동, 조준·사격, 차량·항공기·함선 조종, 건설, 무전 송신 버튼)을 PC 조작과 함께 만든다."
--   → PC 키·마우스·프롬프트마다 터치 대응(버튼 / 자동 / 사유가 있는 None)이 표에 있고, 키 설정이 Config 에 실제로 있고, 소스에 버튼 표지가 있고, 새 PC 키 설정을 표에 안 넣으면 잡힌다(역방향).
return function(t)
	local expect = t.expect
	local TouchParity = t.load("shared/Logic/TouchParity")

	local CONFIG = {
		Build = { Client = { OpenKey = "B", Keys = { Place = "E", Spare = { "Q", "Z" } } } },
		Strings = { Weapon = { ReloadKey = "R" } },
		Farm = { Site = { PromptKey = "F" } },
		Data = { ProbeKey = "X" },
	}
	local SOURCES = {
		["src/client/Ui/BuildView.luau"] = 'local BuildButton = "BuildMenuOpen"  -- 열기 버튼\nlocal PlaceButton = "PlaceButton"',
		["src/client/Controllers/CombatController.luau"] = "if input.KeyCode == Enum.KeyCode.R then",
	}
	local ELEMENT_IDS = { ["BuildOpen.Open"] = true, ["BuildModeBar.Place"] = true }

	local function ctx()
		return {
			Config = CONFIG,
			ReadSource = function(path)
				return SOURCES[path]
			end,
			ElementIds = ELEMENT_IDS,
		}
	end

	local function action(overrides)
		local base = {
			Id = "Build.Open",
			Context = "Menu",
			Pc = { Kind = "Key", ConfigPath = "Build.Client.OpenKey" },
			Touch = {
				Kind = "Button",
				Element = "BuildOpen.Open",
				Source = "src/client/Ui/BuildView.luau",
				Marker = "BuildMenuOpen",
			},
		}
		for key, value in overrides or {} do
			base[key] = value
		end
		return base
	end

	local function problems(actions)
		return TouchParity.audit(actions, ctx())
	end

	local function mentions(list, text)
		for _, line in list do
			if string.find(line, text, 1, true) ~= nil then
				return true
			end
		end
		return false
	end

	t.describe("정상: 빈 배열(통과)", function()
		t.test(
			"키 + 버튼 / 마우스 + 자동 / 프롬프트 + 자동 / Literal 키 + 버튼 이 모두 통과한다",
			function()
				local actions = {
					action(),
					action({
						Id = "Fire",
						Pc = { Kind = "Mouse", Note = "왼쪽 클릭" },
						Touch = { Kind = "Auto", Note = "화면 탭" },
					}),
					action({
						Id = "Farm.Interact",
						Pc = { Kind = "Prompt", ConfigPath = "Farm.Site.PromptKey" },
						Touch = { Kind = "Auto", Note = "프롬프트 탭" },
					}),
					action({
						Id = "Combat.Reload",
						Pc = { Kind = "Key", Literal = "R", Source = "src/client/Controllers/CombatController.luau" },
					}),
				}
				expect(problems(actions)).toEqual({})
			end
		)

		t.test("ConfigPath 가 키 이름 배열이어도 통과한다(예: Keys.Spare)", function()
			expect(problems({ action({ Pc = { Kind = "Key", ConfigPath = "Build.Client.Keys.Spare" } }) })).toEqual({})
		end)
	end)

	t.describe("오류 경로", function()
		t.test(
			"ConfigPath 가 Config 에서 안 풀리거나 키 이름이 아니면 문구에 경로가 들어간다",
			function()
				expect(
					mentions(
						problems({ action({ Pc = { Kind = "Key", ConfigPath = "Build.Client.NoSuchKey" } }) }),
						"Build.Client.NoSuchKey"
					)
				).toBe(true)
				expect(
					mentions(
						problems({ action({ Pc = { Kind = "Key", ConfigPath = "Build.Client" } }) }),
						"Build.Client"
					)
				).toBe(true)
			end
		)

		t.test("Literal 키가 Source 에 없거나 Source 를 못 읽으면 문제", function()
			local missing = action({
				Pc = { Kind = "Key", Literal = "Z", Source = "src/client/Controllers/CombatController.luau" },
			})
			expect(mentions(problems({ missing }), "Z")).toBe(true)
			local unreadable = action({ Pc = { Kind = "Key", Literal = "R", Source = "src/none.luau" } })
			expect(mentions(problems({ unreadable }), "src/none.luau")).toBe(true)
		end)

		t.test("Literal 은 부분 문자열이 아니라 Enum.KeyCode.<이름> 단어로만 인정한다", function()
			local old = SOURCES["src/client/Controllers/CombatController.luau"]
			-- 키 처리가 사라지고 "Reload"·"Rejected" 같은 글자만 남은 파일: R 은 통과하면 안 된다
			SOURCES["src/client/Controllers/CombatController.luau"] =
				"local Reload = 1 -- Rejected\nif input.KeyCode == Enum.KeyCode.F then"
			local reload = action({
				Pc = { Kind = "Key", Literal = "R", Source = "src/client/Controllers/CombatController.luau" },
			})
			expect(mentions(problems({ reload }), "키 R")).toBe(true)
			-- Enum.KeyCode.RightShift 는 R 이 아니다
			SOURCES["src/client/Controllers/CombatController.luau"] = "if input.KeyCode == Enum.KeyCode.RightShift then"
			expect(mentions(problems({ reload }), "키 R")).toBe(true)
			-- 문장 끝(식별자 문자 없음)에서도 찾는다
			SOURCES["src/client/Controllers/CombatController.luau"] = "local k = Enum.KeyCode.R"
			expect(problems({ reload })).toEqual({})
			-- 키 이름 표(NUMBER_KEY_NAMES)의 따옴표 친 이름은 인정한다
			SOURCES["src/client/Controllers/CombatController.luau"] = 'local NUMBER_KEY_NAMES = { "One", "Two" }'
			local slot = action({
				Pc = { Kind = "Key", Literal = "One", Source = "src/client/Controllers/CombatController.luau" },
			})
			expect(problems({ slot })).toEqual({})
			SOURCES["src/client/Controllers/CombatController.luau"] = old
		end)

		t.test(
			"Button: 표지가 소스에 없거나 요소 ID 가 수집되지 않거나 필드가 빠지면 문제",
			function()
				local badMarker = action()
				badMarker.Touch = table.clone(badMarker.Touch)
				badMarker.Touch.Marker = "NoSuchMarker"
				expect(mentions(problems({ badMarker }), "NoSuchMarker")).toBe(true)
				local badElement = action()
				badElement.Touch = table.clone(badElement.Touch)
				badElement.Touch.Element = "Ghost.Button"
				expect(mentions(problems({ badElement }), "Ghost.Button")).toBe(true)
				local noField = action()
				noField.Touch = { Kind = "Button", Element = "BuildOpen.Open" }
				expect(#problems({ noField }) >= 1).toBe(true)
			end
		)

		t.test(
			"Touch.Kind None 은 사유(Waiver)가 있어야 하고, waivers() 가 개수를 센다(목표 0)",
			function()
				local noReason = action({ Touch = { Kind = "None" } })
				expect(mentions(problems({ noReason }), "Waiver")).toBe(true)
				local waived = action({ Touch = { Kind = "None", Waiver = "화면이 좁아 접었다" } })
				expect(problems({ waived })).toEqual({})
				expect(#TouchParity.waivers({ waived, action() })).toBe(1)
				expect(#TouchParity.waivers({ action() })).toBe(0)
			end
		)

		t.test(
			"Auto 는 Note 가 있어야 하고, 모르는 Touch.Kind·빠진 필드·중복 Id 는 문제",
			function()
				expect(#problems({ action({ Touch = { Kind = "Auto" } }) }) >= 1).toBe(true)
				expect(mentions(problems({ action({ Touch = { Kind = "Voice" } }) }), "Voice")).toBe(true)
				local noId = action()
				noId.Id = nil
				expect(#problems({ noId }) >= 1).toBe(true)
				local noContext = action()
				noContext.Context = nil
				expect(#problems({ noContext }) >= 1).toBe(true)
				expect(mentions(problems({ action(), action() }), "중복")).toBe(true)
				local noPc = action()
				noPc.Pc = nil
				expect(#problems({ noPc }) >= 1).toBe(true)
			end
		)
	end)

	t.describe("resolve·collectConfigKeys·missingKeys(역방향)", function()
		t.test("resolve: 점으로 이은 경로, 없으면 nil", function()
			expect(TouchParity.resolve(CONFIG, "Build.Client.OpenKey")).toBe("B")
			expect(TouchParity.resolve(CONFIG, "Build.Client.Keys.Spare")).toEqual({ "Q", "Z" })
			expect(TouchParity.resolve(CONFIG, "Build.Nope.OpenKey")).toBeNil()
			expect(TouchParity.resolve(CONFIG, "Build.Client.OpenKey.Deeper")).toBeNil()
		end)

		t.test(
			"collectConfigKeys: 이름이 Key 로 끝나거나 부모가 Keys 인 문자열(배열) 경로만 정렬해서 모은다",
			function()
				expect(TouchParity.collectConfigKeys(CONFIG)).toEqual({
					"Build.Client.Keys.Place",
					"Build.Client.Keys.Spare",
					"Build.Client.OpenKey",
					"Data.ProbeKey",
					"Farm.Site.PromptKey",
					"Strings.Weapon.ReloadKey",
				})
			end
		)

		t.test(
			"missingKeys: 표의 ConfigPath(그 경로 또는 하위)에 없고 ignore 에도 없는 키만 돌려준다 — 새 PC 키를 표에 안 넣으면 잡힌다",
			function()
				local keys = TouchParity.collectConfigKeys(CONFIG)
				local actions = {
					action(),
					action({ Id = "Place", Pc = { Kind = "Key", ConfigPath = "Build.Client.Keys" } }),
					action({ Id = "Reload", Pc = { Kind = "Key", ConfigPath = "Strings.Weapon.ReloadKey" } }),
				}
				expect(TouchParity.missingKeys(actions, keys, { "Data.ProbeKey" })).toEqual({ "Farm.Site.PromptKey" })
				expect(TouchParity.missingKeys(actions, keys, {})).toEqual({ "Data.ProbeKey", "Farm.Site.PromptKey" })
				expect(TouchParity.missingKeys({}, { "A.Key" }, {})).toEqual({ "A.Key" })
			end
		)

		t.test(
			"하위 경로 일치는 마디 단위다: 'Build.Client.Key' 는 'Build.Client.KeysExtra' 를 덮지 않는다",
			function()
				local actions = { action({ Pc = { Kind = "Key", ConfigPath = "Build.Client.Key" } }) }
				expect(TouchParity.missingKeys(actions, { "Build.Client.KeysExtra" }, {})).toEqual({
					"Build.Client.KeysExtra",
				})
			end
		)
	end)
end
