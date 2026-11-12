--!nonstrict
local luau = require("@lune/luau")

return function(t)
	local debugConfig = table.clone(t.load("shared/Config/Debug"))
	debugConfig.DevTools = table.clone(debugConfig.DevTools)
	debugConfig.DevTools.Enabled = true
	local config = { Debug = debugConfig }
	local rules = t.load("shared/DevTools/Rules")

	t.test("서버 명령 리모트는 권한 없는 요청을 기록하고 처리하지 않는다", function()
		local studio = false
		local captured
		local denials = {}
		local added = { Connect = function() end }
		local roster = {}
		local players = {
			PlayerAdded = added,
			PlayerRemoving = added,
			GetPlayers = function()
				return roster
			end,
		}
		local function node(key)
			return {
				Key = key,
				WaitForChild = function(_, name)
					return node(name)
				end,
			}
		end
		local modules = {
			Config = config,
			Rules = rules,
			EquipmentData = { Vehicles = {} },
			Net = {
				event = function() end,
				onServerInvoke = function(name, handler)
					t.expect(name).toBe("DevTools.Command")
					captured = handler
				end,
			},
		}
		local creatorType = { User = "User", Group = "Group" }
		local groupLookupFailed = false
		local game = {
			CreatorType = creatorType.User,
			CreatorId = 456,
			GetService = function(_, name)
				if name == "Players" then
					return players
				end
				if name == "GroupService" then
					return {
						GetGroupInfoAsync = function(_, groupId)
							t.expect(groupId).toBe(999)
							if groupLookupFailed then
								error("group unavailable")
							end
							return { Owner = { Id = 789 } }
						end,
					}
				end
				if name == "RunService" then
					return {
						IsStudio = function()
							return studio
						end,
					}
				end
				return node(name)
			end,
		}
		local script = { Parent = { Parent = node("Server") } }
		local chunk = luau.load(t.readFile("src/server/DevTools/DevTools.luau"), {
			environment = {
				game = game,
				Enum = { CreatorType = creatorType },
				script = script,
				require = function(module)
					return modules[module.Key] or {}
				end,
				warn = function(message)
					table.insert(denials, message)
				end,
			},
		})
		local tool = chunk()
		tool.Init({ Services = {} })
		local outsider = { Parent = players, UserId = 123, Name = "modops_yourgame", DisplayName = "Dark_Dragon2024" }
		local owner = { Parent = players, UserId = config.Debug.DevTools.AllowedUserIds[1], Name = "ChangedName" }
		t.expect(captured(outsider, "Access")).toBe(false)
		t.expect(captured(outsider, "Free")).toBe(false)
		t.expect(captured(outsider, "Faction", "Military")).toBe(false)
		t.expect(tool.hasFreeSummon(outsider)).toBe(false)
		t.expect(#denials).toBe(3)
		t.expect(string.find(denials[1], "123", 1, true) ~= nil).toBe(true)
		t.expect(captured(owner, "Free")).toBe(true)
		t.expect(tool.hasFreeSummon(owner)).toBe(true)
		t.expect(captured({ Parent = players, UserId = 456 }, "Access")).toBe(true)
		game.CreatorType, game.CreatorId = creatorType.Group, 999
		tool.Init({ Services = {} })
		local panelGranted = false
		local groupOwner = {
			Parent = players,
			UserId = 789,
			CharacterAdded = {
				Connect = function()
					return {}
				end,
			},
			SetAttribute = function(_, key, value)
				panelGranted = key == "DevToolsAllowed" and value == true
			end,
		}
		table.insert(roster, groupOwner)
		groupLookupFailed = true
		tool.Start()
		t.expect(captured(groupOwner, "Access")).toBe(false)
		t.expect(panelGranted).toBe(false)
		t.expect(captured(owner, "Access")).toBe(true)
		groupLookupFailed = false
		tool.Start()
		t.expect(captured(groupOwner, "Access")).toBe(true)
		t.expect(panelGranted).toBe(true)
		t.expect(captured({ Parent = players, UserId = 999 }, "Access")).toBe(false)
		studio = true
		t.expect(captured(outsider, "Access")).toBe(true)
		outsider.Parent = nil
		t.expect(captured(outsider, "Access")).toBe(false)
	end)
end
