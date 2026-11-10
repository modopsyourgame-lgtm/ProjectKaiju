--!nonstrict
-- 9b fracture-lune: tools/fracture/lib/FractureCli(순수 Luau) 시험. Blender 없이 가짜 입력만 쓴다. 계약: docs/stages/stage-9b.md §3.1~§3.3·§9.
-- 사양 문장: "Blender가 없으면 winget으로 설치하고, 헤드리스(blender -b -P)로 실행한다." · "json이 없으면 처리하지 말고 목록으로 보고한다."
local FractureCli = require("../../../tools/fracture/lib/FractureCli")

return function(t)
	local function v(major, minor, patch)
		return { Major = major, Minor = minor, Patch = patch }
	end

	-- 가짜 디스크: 폴더 경로 → 항목 이름 목록
	local function fakeDisk(tree)
		return function(path)
			return tree[path] or {}
		end
	end

	t.describe("parseCommand: 명령줄 해석", function()
		t.test("명령 네 가지를 읽고 기본값은 비어 있다", function()
			for _, name in { "run", "selftest", "check", "install" } do
				local parsed, problem = FractureCli.parseCommand({ name })
				t.expect(problem).toBeNil()
				t.expect(parsed.Command).toBe(name)
				t.expect(parsed.UpdateSamples).toBe(false)
				t.expect(parsed.Only).toBeNil()
				t.expect(parsed.InputDir).toBeNil()
			end
		end)

		t.test(
			"run: --only 는 쉼표 목록(공백·빈 항목·중복 제거), --input 은 폴더, 구분자 -- 는 건너뛴다",
			function()
				local parsed =
					FractureCli.parseCommand({ "--", "run", "--only", "A, B,,A", "--input", "내 폴더/건물" })
				t.expect(parsed.Only).toEqual({ "A", "B" })
				t.expect(parsed.InputDir).toBe("내 폴더/건물")
				local inline = FractureCli.parseCommand({ "run", "--only=X,Y", "--input=dir" })
				t.expect(inline.Only).toEqual({ "X", "Y" })
				t.expect(inline.InputDir).toBe("dir")
			end
		)

		t.test("selftest: --update-samples", function()
			local parsed = FractureCli.parseCommand({ "selftest", "--update-samples" })
			t.expect(parsed.UpdateSamples).toBe(true)
		end)

		t.test(
			"오류 경로: 명령 없음(사용법)·알 수 없는 명령·알 수 없는 옵션·값 누락·명령에 맞지 않는 옵션",
			function()
				local none, usage = FractureCli.parseCommand({})
				t.expect(none).toBeNil()
				t.expect(usage).toContain("사용법")
				local unknown, unknownProblem = FractureCli.parseCommand({ "build" })
				t.expect(unknown).toBeNil()
				t.expect(unknownProblem).toContain("알 수 없는 명령: build")
				local cases = {
					{ { "run", "--bogus" }, "알 수 없는 옵션: --bogus" },
					{ { "run", "--only" }, "--only 뒤에 값이 필요하다" },
					{ { "run", "--only", "--input", "x" }, "--only 뒤에 값이 필요하다" },
					{ { "run", "--only", " , " }, "--only 뒤에 건물 이름이 필요하다" },
					{ { "run", "--input" }, "--input 뒤에 값이 필요하다" },
					{ { "check", "--only", "A" }, "--only 는 run 명령에서만" },
					{ { "selftest", "--input", "x" }, "--input 은 run 명령에서만" },
					{ { "run", "--update-samples" }, "--update-samples 는 selftest 명령에서만" },
					{ { "selftest", "--update-samples=1" }, "값을 받지 않는다" },
					{ { "run", "extra" }, "알 수 없는 옵션: extra" },
				}
				for _, case in cases do
					local parsed, problem = FractureCli.parseCommand(case[1])
					t.expect(parsed).toBeNil()
					t.expect(problem).toContain(case[2])
				end
			end
		)
	end)

	t.describe("Blender 버전", function()
		t.test("parseBlenderVersion: `blender --version` 출력에서 읽는다", function()
			t.expect(FractureCli.parseBlenderVersion("Blender 4.2.3 LTS\n\tbuild date: 2024")).toEqual(v(4, 2, 3))
			t.expect(FractureCli.parseBlenderVersion("Blender 5.3.0\n\tbuild date: 2026-11-10")).toEqual(v(5, 3, 0))
			t.expect(FractureCli.parseBlenderVersion("Blender 4.5")).toEqual(v(4, 5, 0))
			t.expect(FractureCli.parseBlenderVersion("blender 3.6.12")).toEqual(v(3, 6, 12))
		end)

		t.test("parseBlenderVersion: 못 읽으면 nil(빈 문자열·다른 프로그램·숫자 없음)", function()
			t.expect(FractureCli.parseBlenderVersion("")).toBeNil()
			t.expect(FractureCli.parseBlenderVersion("Python 3.13.0")).toBeNil()
			t.expect(FractureCli.parseBlenderVersion("Blender unknown")).toBeNil()
			t.expect(FractureCli.parseBlenderVersion("Blender 5")).toBeNil()
		end)

		t.test("compareVersions: 주·부·패치 순서로 비교하고 숫자로 비교한다(4.10 > 4.9)", function()
			t.expect(FractureCli.compareVersions(v(5, 0, 0), v(4, 9, 9))).toBeGreaterThan(0)
			t.expect(FractureCli.compareVersions(v(4, 2, 0), v(4, 10, 0))).toBeLessThan(0)
			t.expect(FractureCli.compareVersions(v(4, 2, 3), v(4, 2, 1))).toBeGreaterThan(0)
			t.expect(FractureCli.compareVersions(v(4, 2, 1), v(4, 2, 3))).toBeLessThan(0)
			t.expect(FractureCli.compareVersions(v(4, 2, 3), v(4, 2, 3))).toBe(0)
		end)
	end)

	t.describe("candidatePaths: Blender 후보 경로", function()
		local ENV = {
			PATH = "C:\\Windows\\System32;C:\\Tools\\Blender;C:\\Program Files\\Blender Foundation\\Blender 4.2\\",
			LOCALAPPDATA = "C:\\Users\\me\\AppData\\Local",
			PROGRAMFILES = "C:\\Program Files", -- Windows 는 철자가 섞인다(대소문자 무시)
		}
		local DISK = fakeDisk({
			["C:/Windows/System32"] = { "cmd.exe" },
			["C:/Tools/Blender"] = { "readme.txt", "Blender.EXE" },
			["C:/Program Files/Blender Foundation/Blender 4.2"] = { "blender.exe" },
			["C:/Program Files/Blender Foundation"] = { "Blender 4.2", "Blender 5.3", "Blender 4.10", "Notes.txt" },
			["C:/Users/me/AppData/Local/Programs/Blender Foundation"] = { "Blender 3.6", "Blender 4.0" },
			["C:/Users/me/AppData/Local/Programs/BlenderPortable"] = {
				"blender-4.1.0-windows-x64",
				"blender-4.5.2-windows-x64",
				"blender.exe",
				"readme.txt",
			},
		})

		t.test(
			"순서: PATH → Program Files(버전 높은 순) → LocalAppData → 포터블(폴더 버전 높은 순)",
			function()
				local list = FractureCli.candidatePaths(ENV, "windows", DISK)
				t.expect(list).toEqual({
					"C:/Tools/Blender/blender.exe",
					"C:/Program Files/Blender Foundation/Blender 4.2/blender.exe", -- PATH 에 든 것이 먼저(같은 경로는 한 번만)
					"C:/Program Files/Blender Foundation/Blender 5.3/blender.exe",
					"C:/Program Files/Blender Foundation/Blender 4.10/blender.exe", -- 4.10 > 4.2 는 숫자 비교
					"C:/Users/me/AppData/Local/Programs/Blender Foundation/Blender 4.0/blender.exe",
					"C:/Users/me/AppData/Local/Programs/Blender Foundation/Blender 3.6/blender.exe",
					"C:/Users/me/AppData/Local/Programs/BlenderPortable/blender-4.5.2-windows-x64/blender.exe",
					"C:/Users/me/AppData/Local/Programs/BlenderPortable/blender-4.1.0-windows-x64/blender.exe",
					"C:/Users/me/AppData/Local/Programs/BlenderPortable/blender.exe",
				})
			end
		)

		t.test("같은 경로는 한 번만(PATH 와 Program Files 가 겹치는 4.2, 대소문자 무시)", function()
			local list = FractureCli.candidatePaths(ENV, "windows", DISK)
			local seen = {}
			for _, path in list do
				local key = string.lower(path)
				t.expect(seen[key]).toBeNil()
				seen[key] = true
			end
			-- PATH 쪽 표기가 먼저 들어가 있어도 같은 파일이면 한 번만 남는다
			local overlapEnv = { PATH = "C:\\Program Files\\Blender Foundation\\Blender 4.2" }
			local overlap = FractureCli.candidatePaths(overlapEnv, "windows", DISK)
			local count = 0
			for _, path in overlap do
				if string.lower(path) == "c:/program files/blender foundation/blender 4.2/blender.exe" then
					count += 1
				end
			end
			t.expect(count).toBe(1)
		end)

		t.test("PATH 는 그 폴더에 blender 실행 파일이 실제로 있을 때만 후보가 된다", function()
			local list = FractureCli.candidatePaths({ PATH = "C:\\Windows\\System32" }, "windows", DISK)
			for _, path in list do
				t.expect(path).never.toContain("System32")
			end
		end)

		t.test("환경 변수가 없으면 기본 Program Files 와 USERPROFILE 로 대신한다", function()
			local disk = fakeDisk({
				["C:/Program Files/Blender Foundation"] = { "Blender 5.3" },
				["C:/Users/me/AppData/Local/Programs/BlenderPortable"] = { "blender-4.0.0-windows-x64" },
			})
			local list = FractureCli.candidatePaths({ USERPROFILE = "C:\\Users\\me" }, "windows", disk)
			t.expect(list[1]).toBe("C:/Program Files/Blender Foundation/Blender 5.3/blender.exe")
			t.expect(list[2])
				.toBe("C:/Users/me/AppData/Local/Programs/BlenderPortable/blender-4.0.0-windows-x64/blender.exe")
			t.expect(FractureCli.candidatePaths({}, "windows", fakeDisk({}))).toEqual({})
		end)

		t.test("macOS·Linux 는 표준 위치", function()
			t.expect(FractureCli.candidatePaths({}, "macos", fakeDisk({}))).toEqual({
				"/Applications/Blender.app/Contents/MacOS/Blender",
			})
			local linux = FractureCli.candidatePaths(
				{ PATH = "/opt/blender:/usr/bin" },
				"linux",
				fakeDisk({
					["/opt/blender"] = { "blender" },
				})
			)
			t.expect(linux[1]).toBe("/opt/blender/blender")
			t.expect(linux).toContain("/usr/bin/blender")
		end)
	end)

	t.describe("buildBlenderArgs / wingetArgs", function()
		local SPEC = {
			ScriptPath = "C:/roblox/ProjectKaiju/tools/fracture/blender_main.py",
			ConfigPath = "C:/roblox/Project Kaiju/out/_run/config.json", -- 공백이 든 경로도 그대로
			Command = "run",
			ResultPath = "C:/roblox/ProjectKaiju/tools/fracture/out/_run/run_result.json",
		}

		t.test(
			"blender -b --factory-startup --python-exit-code N -P 스크립트 -- --command … (§3.2 형식)",
			function()
				local args = FractureCli.buildBlenderArgs(SPEC, 3)
				t.expect(args).toEqual({
					"-b",
					"--factory-startup",
					"--python-exit-code",
					"3",
					"-P",
					SPEC.ScriptPath,
					"--",
					"--command",
					"run",
					"--config",
					SPEC.ConfigPath,
					"--result",
					SPEC.ResultPath,
				})
			end
		)

		t.test("선택 값은 있을 때만, 정해진 순서로 붙고 경로는 그대로 보존된다", function()
			local full = table.clone(SPEC)
			full.Command = "selftest"
			full.InputDir = "D:/입력 폴더"
			full.OutDir = "D:/out"
			full.PreviewDir = "D:/preview"
			full.SamplesDir = "D:/samples"
			full.WorkDir = "D:/out/_selftest"
			full.Only = { "A", "B" }
			full.UpdateSamples = true
			local args = FractureCli.buildBlenderArgs(full, 7)
			local tail = {}
			for i = 14, #args do
				table.insert(tail, args[i])
			end
			t.expect(args[4]).toBe("7")
			t.expect(args[9]).toBe("selftest")
			t.expect(tail).toEqual({
				"--input-dir",
				"D:/입력 폴더",
				"--out-dir",
				"D:/out",
				"--preview-dir",
				"D:/preview",
				"--samples-dir",
				"D:/samples",
				"--work-dir",
				"D:/out/_selftest",
				"--only",
				"A,B",
				"--update-samples",
			})
			-- UpdateSamples=false·빈 Only 는 붙지 않는다
			local plain = table.clone(SPEC)
			plain.Only = {}
			plain.UpdateSamples = false
			t.expect(#FractureCli.buildBlenderArgs(plain, 3)).toBe(13)
		end)

		t.test("wingetArgs: 조용한 설치 인자 고정, 패키지 ID 는 인자", function()
			t.expect(FractureCli.wingetArgs("BlenderFoundation.Blender")).toEqual({
				"install",
				"--id",
				"BlenderFoundation.Blender",
				"-e",
				"--accept-package-agreements",
				"--accept-source-agreements",
				"--silent",
			})
			t.expect(FractureCli.wingetArgs("Other.Id")[3]).toBe("Other.Id")
		end)
	end)

	t.describe("summarizeRun: 사양 '.json 이 없으면 처리하지 말고 목록으로 보고한다'", function()
		local function joined(lines)
			return table.concat(lines, "\n")
		end

		t.test("모두 통과 → 종료 코드 0, 건물마다 한 줄에 조각 수·삼각형", function()
			local lines, code = FractureCli.summarizeRun({
				Schema = 1,
				Command = "run",
				Ok = true,
				BlenderVersion = "5.3.0",
				Elapsed = 12.34,
				Buildings = {
					{ Name = "Tower", Status = "Passed", Pieces = 128, TotalTriangles = 9400, OutDir = "out/Tower" },
				},
				Skipped = {},
			})
			t.expect(code).toBe(0)
			local text = joined(lines)
			t.expect(text).toContain("[통과] Tower")
			t.expect(text).toContain("조각 128개")
			t.expect(text).toContain("삼각형 9400개")
			t.expect(text).toContain("Blender 5.3.0")
			t.expect(text).toContain("결과: 통과")
		end)

		t.test("건너뜀(json 없음)만 있어도 종료 코드 0, 목록에 이름이 나온다", function()
			local lines, code = FractureCli.summarizeRun({
				Schema = 1,
				Command = "run",
				Ok = true,
				Buildings = {},
				Skipped = { { Name = "OldHouse", Reason = "NoJson" }, { Name = "Barn", Reason = "Other" } },
			})
			t.expect(code).toBe(0)
			local text = joined(lines)
			t.expect(text).toContain("건너뜀 2개")
			t.expect(text).toContain("OldHouse")
			t.expect(text).toContain(".json")
			t.expect(text).toContain("Barn: Other")
		end)

		t.test("입력 없음 → 안내 문구, 종료 코드 0", function()
			local lines, code = FractureCli.summarizeRun({
				Schema = 1,
				Command = "run",
				Ok = true,
				NoInput = true,
				Buildings = {},
				Skipped = {},
			})
			t.expect(code).toBe(0)
			t.expect(joined(lines)).toContain("입력 없음")
		end)

		t.test(
			"실패·오류 건물이 있으면 종료 코드 1, 실패한 검사와 오류 사유가 나온다",
			function()
				local lines, code = FractureCli.summarizeRun({
					Schema = 1,
					Command = "run",
					Ok = false,
					Buildings = {
						{ Name = "Good", Status = "Passed", Pieces = 4 },
						{
							Name = "Bad",
							Status = "Failed",
							Pieces = 10,
							Checks = {
								{ Id = "CapsClosed", Ok = true },
								{ Id = "PieceTriangleCap", Ok = false, Detail = "조각 X_00_01 이 2300개" },
							},
						},
						{ Name = "Broken", Status = "Error", Errors = { "BadInput: GLB 를 읽지 못했다" } },
					},
					Skipped = {},
				})
				t.expect(code).toBe(1)
				local text = joined(lines)
				t.expect(text).toContain("[통과] Good")
				t.expect(text).toContain("[실패] Bad")
				t.expect(text).toContain("[오류] Broken")
				t.expect(text).toContain("실패한 검사 PieceTriangleCap: 조각 X_00_01 이 2300개")
				t.expect(text).never.toContain("실패한 검사 CapsClosed")
				t.expect(text).toContain("BadInput: GLB 를 읽지 못했다")
				t.expect(text).toContain("결과: 실패")
			end
		)

		t.test(
			"Ok 가 true 여도 통과하지 못한 건물이 있으면 1, Ok 가 false 면 건물이 없어도 1",
			function()
				local _, mixed = FractureCli.summarizeRun({
					Schema = 1,
					Command = "run",
					Ok = true,
					Buildings = { { Name = "X", Status = "Failed" } },
					Skipped = {},
				})
				t.expect(mixed).toBe(1)
				local _, notOk = FractureCli.summarizeRun({
					Schema = 1,
					Command = "run",
					Ok = false,
					Buildings = {},
					Skipped = {},
				})
				t.expect(notOk).toBe(1)
			end
		)
	end)

	t.describe("summarizeSelftest", function()
		t.test("모든 케이스 통과 → 0", function()
			local lines, code = FractureCli.summarizeSelftest({
				Schema = 1,
				Command = "selftest",
				Ok = true,
				Cases = { { Id = "core-tests", Ok = true, Detail = "42개" }, { Id = "sample-box", Ok = true } },
			})
			t.expect(code).toBe(0)
			t.expect(table.concat(lines, "\n")).toContain("[통과] core-tests - 42개")
			t.expect(table.concat(lines, "\n")).toContain("통과 (2/2)")
		end)

		t.test(
			"실패 케이스가 있으면 1(Ok 가 true 라고 적혀 있어도), 케이스가 없어도 1",
			function()
				local lines, code = FractureCli.summarizeSelftest({
					Schema = 1,
					Command = "selftest",
					Ok = true,
					Cases = {
						{ Id = "a", Ok = true },
						{ Id = "determinism", Ok = false, Detail = "manifest 가 다르다" },
					},
				})
				t.expect(code).toBe(1)
				t.expect(table.concat(lines, "\n")).toContain("[실패] determinism - manifest 가 다르다")
				local _, noCases =
					FractureCli.summarizeSelftest({ Schema = 1, Command = "selftest", Ok = true, Cases = {} })
				t.expect(noCases).toBe(1)
				local _, notOk = FractureCli.summarizeSelftest({
					Schema = 1,
					Command = "selftest",
					Ok = false,
					Cases = { { Id = "a", Ok = true } },
				})
				t.expect(notOk).toBe(1)
			end
		)
	end)

	t.describe("checkResultShape: 결과 JSON 이 계약(§3.3)과 맞는가", function()
		local function runResult()
			return {
				Schema = 1,
				Command = "run",
				BlenderVersion = "5.3.0",
				Ok = true,
				NoInput = false,
				Elapsed = 1.5,
				Buildings = {
					{
						Name = "A",
						Status = "Passed",
						Pieces = 3,
						TotalTriangles = 30,
						Errors = {},
						Checks = { { Id = "ManifestValid", Ok = true, Detail = "" } },
						OutDir = "x",
					},
				},
				Skipped = { { Name = "B", Reason = "NoJson" } },
			}
		end
		local function selftestResult()
			return { Schema = 1, Command = "selftest", Ok = true, Cases = { { Id = "a", Ok = true, Detail = "ok" } } }
		end

		t.test("올바른 run·selftest 결과는 nil", function()
			t.expect(FractureCli.checkResultShape(runResult(), "run")).toBeNil()
			t.expect(FractureCli.checkResultShape(selftestResult(), "selftest")).toBeNil()
		end)

		t.test("표가 아니거나 Schema·Command·Ok 가 어긋나면 오류 문구", function()
			t.expect(FractureCli.checkResultShape(nil, "run")).toBeType("string")
			t.expect(FractureCli.checkResultShape("x", "run")).toBeType("string")
			t.expect(FractureCli.checkResultShape(runResult(), "build")).toBeType("string")
			local wrongSchema = runResult()
			wrongSchema.Schema = 2
			t.expect(FractureCli.checkResultShape(wrongSchema, "run")).toContain("Schema")
			t.expect(FractureCli.checkResultShape(runResult(), "selftest")).toContain("Command")
			local noOk = runResult()
			noOk.Ok = nil
			t.expect(FractureCli.checkResultShape(noOk, "run")).toContain("Ok")
			local strOk = runResult()
			strOk.Ok = "true"
			t.expect(FractureCli.checkResultShape(strOk, "run")).toContain("Ok")
		end)

		t.test("run: 필드 누락·타입 오류·잘못된 Status", function()
			local cases = {
				{
					function(r)
						r.Buildings = nil
					end,
					"Buildings",
				},
				{
					function(r)
						r.Buildings = { a = 1 }
					end,
					"Buildings",
				},
				{
					function(r)
						r.Skipped = nil
					end,
					"Skipped",
				},
				{
					function(r)
						r.Skipped = { { Name = "B" } }
					end,
					"Skipped[1]",
				},
				{
					function(r)
						r.Buildings[1].Name = 5
					end,
					"Buildings[1]",
				},
				{
					function(r)
						r.Buildings[1].Status = "Done"
					end,
					"Status",
				},
				{
					function(r)
						r.Buildings[1].Pieces = "3"
					end,
					"Pieces",
				},
				{
					function(r)
						r.Buildings[1].Errors = "x"
					end,
					"Errors",
				},
				{
					function(r)
						r.Buildings[1].Errors = { 1 }
					end,
					"Errors",
				},
				{
					function(r)
						r.Buildings[1].Checks = { { Id = "A" } }
					end,
					"Checks",
				},
				{
					function(r)
						r.NoInput = "no"
					end,
					"NoInput",
				},
				{
					function(r)
						r.Elapsed = "fast"
					end,
					"Elapsed",
				},
			}
			for _, case in cases do
				local r = runResult()
				case[1](r)
				t.expect(FractureCli.checkResultShape(r, "run")).toContain(case[2])
			end
		end)

		t.test("selftest: Cases 누락·항목 타입 오류", function()
			local missing = selftestResult()
			missing.Cases = nil
			t.expect(FractureCli.checkResultShape(missing, "selftest")).toContain("Cases")
			local bad = selftestResult()
			bad.Cases[1].Ok = "yes"
			t.expect(FractureCli.checkResultShape(bad, "selftest")).toContain("Cases[1]")
			local badDetail = selftestResult()
			badDetail.Cases[1].Detail = 5
			t.expect(FractureCli.checkResultShape(badDetail, "selftest")).toContain("Detail")
		end)
	end)
end
