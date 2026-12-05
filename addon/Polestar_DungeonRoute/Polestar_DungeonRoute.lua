local ADDON = ...
local API = Polestar and Polestar.API
if not (API and API.version == 1 and API.Dungeons and API.Dungeons.GetTasks) then
	return
end

PolestarDungeonRouteDB = PolestarDungeonRouteDB or {}
local DB = PolestarDungeonRouteDB
local frame = CreateFrame("Frame")
local snapshot, dungeons
local dirty = true
local completedNotice = false

local function say(message)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cff70c0ffPolestar Dungeon Route:|r " .. tostring(message))
	end
end

local function chooseInitial()
	if DB.finished then return nil end
	if DB.activeKey then return DB.activeKey end
	if not dungeons or #dungeons == 0 then return nil end
	local level = UnitLevel and UnitLevel("player") or 1
	for _, dungeon in ipairs(dungeons) do
		if dungeon.quests and ((dungeon.quests.A or 0) + (dungeon.quests.H or 0)) > 0
			and (not dungeon.minLevel or dungeon.minLevel <= level) then
			DB.activeKey = dungeon.key
			return DB.activeKey
		end
	end
	for _, dungeon in ipairs(dungeons) do
		if dungeon.quests and ((dungeon.quests.A or 0) + (dungeon.quests.H or 0)) > 0 then
			DB.activeKey = dungeon.key
			return DB.activeKey
		end
	end
end

local function refresh()
	local list, reason = API.Dungeons.List()
	if not list then
		snapshot, dungeons = nil, nil
		say("副本数据暂不可用：" .. tostring(reason))
		return
	end
	dungeons = list
	local key = chooseInitial()
	if not key then snapshot = nil; return end
	local result, why = API.Dungeons.GetTasks(key)
	if not result then
		snapshot = nil
		say("无法读取当前副本任务：" .. tostring(why))
		return
	end
	snapshot = result
	if result.complete then
		local nextDungeon
		local passed = false
		for _, dungeon in ipairs(dungeons) do
			if passed and dungeon.quests and ((dungeon.quests.A or 0) + (dungeon.quests.H or 0)) > 0 then
				nextDungeon = dungeon
				break
			end
			if dungeon.key == key then passed = true end
		end
		if nextDungeon then
			DB.activeKey = nextDungeon.key
			snapshot = API.Dungeons.GetTasks(DB.activeKey)
			say("已完成 " .. result.dungeon.name .. " 的全部关联任务，切换到 " .. nextDungeon.name)
		else
			DB.finished = true
			DB.activeKey = nil
			if not completedNotice then say("所有副本关联任务均已完成。副本路线已结束，不再推荐其他任务。") end
			completedNotice = true
			snapshot = result
		end
	end
	dirty = false
end

local function statusLabel(status)
	local labels = {
		completed = "已完成", active = "已接取", ready = "可交付",
		available = "可接取", waiting_level = "等级不足，等待等级",
		blocked_prerequisite = "等待前置任务", unresolved = "数据未解析",
	}
	return labels[status] or tostring(status)
end

local function show()
	if dirty or not snapshot then refresh() end
	if not snapshot then say("当前没有可显示的副本任务。"); return end
	say("当前副本：" .. snapshot.dungeon.name .. "；角色等级：" .. tostring(snapshot.level))
	for _, task in ipairs(snapshot.tasks or {}) do
		local prefix = task.kind == "prerequisite" and "[野外前置] " or task.kind == "follow_up" and "[后续] " or ""
		say(prefix .. task.title .. "（" .. task.id .. "）— " .. statusLabel(task.status))
	end
	if #(snapshot.unresolved or {}) > 0 then
		say("有未解析任务数据：" .. table.concat(snapshot.unresolved, ", ") .. "；不会将其视为完成。")
	end
	if snapshot.complete then say("本副本任务全部完成。") end
end

SLASH_POLESTARDUNGEONROUTE1 = "/pdr"
SlashCmdList.POLESTARDUNGEONROUTE = function(message)
	message = (message or ""):lower()
	if message == "reset" then
		DB.activeKey, DB.finished = nil, nil
		completedNotice = false
		dirty = true
		say("已重置副本路线。")
	elseif message == "refresh" then
		dirty = true
		show()
	else
		show()
	end
end

frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("QUEST_ACCEPTED")
frame:RegisterEvent("QUEST_REMOVED")
frame:RegisterEvent("QUEST_TURNED_IN")
frame:RegisterEvent("QUEST_LOG_UPDATE")
frame:RegisterEvent("PLAYER_LEVEL_UP")
frame:SetScript("OnEvent", function(self, event)
	dirty = true
	if event == "PLAYER_LOGIN" and DB.finished then completedNotice = true end
	if event == "PLAYER_LOGIN" or event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED"
		or event == "QUEST_TURNED_IN" or event == "QUEST_LOG_UPDATE" or event == "PLAYER_LEVEL_UP" then
		refresh()
	end
end)

say("已加载。输入 /pdr 查看副本任务，/pdr reset 重置路线。")
