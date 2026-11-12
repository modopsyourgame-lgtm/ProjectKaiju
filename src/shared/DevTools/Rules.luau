--!strict
local Rules = {}

function Rules.allowed(config: any, studio: boolean, userId: number, ownerUserId: number?): boolean
	return config.Enabled == true
		and (studio or userId == ownerUserId or table.find(config.AllowedUserIds, userId) ~= nil)
end

function Rules.integer(value: any, minimum: number, maximum: number): number?
	local numberValue = if type(value) == "string"
			and #value <= 12
			and string.match(value, "^%d+$")
		then tonumber(value)
		else value
	if
		type(numberValue) == "number"
		and numberValue >= minimum
		and numberValue <= maximum
		and numberValue == math.floor(numberValue)
	then
		return numberValue
	end
	return nil
end

function Rules.spawnSlot(slots: { [any]: number }, key: any): number
	if slots[key] ~= nil then
		return slots[key]
	end
	local occupied = {}
	for _, slot in slots do
		occupied[slot] = true
	end
	local slot = 1
	while occupied[slot] do
		slot += 1
	end
	slots[key] = slot
	return slot
end

return Rules
