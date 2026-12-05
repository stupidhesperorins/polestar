local ADDON = ...
local API = Polestar and Polestar.API
if not (API and API.version == 1 and API.Dungeons and API.Dungeons.GetTasks) then return end

PolestarDungeonRouteDB = PolestarDungeonRouteDB or {}
local DB = PolestarDungeonRouteDB
local events = CreateFrame("Frame")
local snapshot, dungeons, message
local dirty = true
local side

local function say(text)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cff70c0ffPolestar Dungeon Route:|r " .. tostring(text))
	end
end

local function playerSide()
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	return faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
end

local function hasTasks(dungeon)
	return side and dungeon and dungeon.quests and (dungeon.quests[side] or 0) > 0
end

local function chooseInitial()
	if DB.finished then return nil end
	if DB.activeKey then
		for _, dungeon in ipairs(dungeons or {}) do
			if dungeon.key == DB.activeKey and hasTasks(dungeon) then return DB.activeKey end
		end
		DB.activeKey = nil
	end
	if not dungeons then return nil end
	local level = UnitLevel and UnitLevel("player") or 1
	local best, bestLevel
	for _, dungeon in ipairs(dungeons) do
		local minLevel = dungeon.floor or dungeon.minLevel or 1
		if hasTasks(dungeon) and minLevel <= level and (not bestLevel or minLevel >= bestLevel) then
			best, bestLevel = dungeon, minLevel
		end
	end
	-- Start at the highest dungeon level the character has reached, rather
	-- than sending a high-level character back to the first low-level instance.
	if best then
		DB.activeKey = best.key
		return DB.activeKey
	end
	for _, dungeon in ipairs(dungeons) do
		if hasTasks(dungeon) then
			DB.activeKey = dungeon.key
			return DB.activeKey
		end
	end
end

local function nextDungeon(key)
	local passed = false
	for _, dungeon in ipairs(dungeons or {}) do
		if passed and hasTasks(dungeon) then return dungeon end
		if dungeon.key == key then passed = true end
	end
end

local function refresh()
	dirty = false
	side = playerSide()
	if not side then
		snapshot, message = nil, "角色阵营尚未读取。"
		return
	end
	if DB.faction and DB.faction ~= side then
		DB.activeKey, DB.finished = nil, nil
	end
	DB.faction = side
	local list, reason = API.Dungeons.List()
	if not list then
		snapshot, dungeons = nil, nil
		message = "副本数据暂不可用：" .. tostring(reason)
		return
	end
	dungeons = list
	local key = chooseInitial()
	if not key then
		snapshot = nil
		message = DB.finished and "当前路线中的全部副本关联任务均已完成。路线已结束，不再推荐其他任务。"
			or "当前阵营没有可追踪的副本任务，或副本数据尚未加载。"
		return
	end
	local result, why = API.Dungeons.GetTasks(key)
	if not result then
		snapshot = nil
		message = "无法读取当前副本任务：" .. tostring(why)
		return
	end
	snapshot, message = result, nil
	local completedNames = {}
	while result and result.complete do
		completedNames[#completedNames + 1] = result.dungeon.name
		local following = nextDungeon(key)
		if not following then
			DB.activeKey, DB.finished = nil, true
			message = "当前路线中的全部副本关联任务均已完成。路线已结束，不再推荐其他任务。"
			say(message)
			return
		end
		local nextSnapshot, nextWhy = API.Dungeons.GetTasks(following.key)
		if not nextSnapshot then
			message = "已完成当前副本，但下一个副本数据暂不可用：" .. tostring(nextWhy)
			return
		end
		DB.activeKey = following.key
		key, result, snapshot = following.key, nextSnapshot, nextSnapshot
	end
	if #completedNames > 0 then
		say("已完成 " .. table.concat(completedNames, "、") .. " 的全部关联任务，现追踪 " .. snapshot.dungeon.name .. "。")
	end
end

local statusText = {
	completed = "已完成",
	active = "已接取",
	ready = "可交付",
	available = "可接取",
	waiting_level = "等级不足，等待等级",
	blocked_prerequisite = "等待必需前置任务",
	blocked_parent = "先接取父任务并保留在任务日志",
	missed_parent = "父任务已交付，子任务可能已错过",
	blocked_requirement = "条件未满足",
	unresolved = "数据待确认",
	superseded = "已被互斥任务关闭",
}

local panel = CreateFrame("Frame", "PolestarDungeonRoutePanel", UIParent)
panel:SetSize(560, 570)
panel:SetPoint("CENTER")
panel:SetFrameStrata("DIALOG")
panel:SetMovable(true)
panel:EnableMouse(true)
panel:RegisterForDrag("LeftButton")
panel:SetScript("OnDragStart", function(self) self:StartMoving() end)
panel:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
panel:Hide()

local background = panel:CreateTexture(nil, "BACKGROUND")
background:SetAllPoints()
background:SetColorTexture(0.025, 0.035, 0.055, 0.96)

local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -16)
title:SetText("Polestar · 副本任务路线")

local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
close:SetScript("OnClick", function() panel:Hide() end)

local summaryText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
summaryText:SetPoint("TOPLEFT", panel, "TOPLEFT", 18, -48)
summaryText:SetWidth(340)
summaryText:SetJustifyH("LEFT")

local scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -82)
scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -34, 18)

local content = CreateFrame("Frame", nil, scroll)
content:SetSize(500, 1)
scroll:SetScrollChild(content)

content.rows = content.rows or {}
local rowCount = 0
local function clearRows()
	rowCount = 0
	for _, row in ipairs(content.rows or {}) do row:Hide(); row:SetText("") end
end

local function addRow(text, y)
	rowCount = rowCount + 1
	local row = content.rows[rowCount]
	if not row then
		row = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
		row:SetWidth(490)
		row:SetJustifyH("LEFT")
		row:SetWordWrap(true)
		content.rows[rowCount] = row
	end
	row:ClearAllPoints()
	row:SetPoint("TOPLEFT", content, "TOPLEFT", 6, y)
	row:SetText(text)
	row:Show()
	return row
end

local function render()
	if not panel:IsShown() then return end
	if dirty then refresh() end
	clearRows()
	if message then
		summaryText:SetText(message)
		content:SetHeight(1)
		scroll:SetVerticalScroll(0)
		return
	end
	if not snapshot then
		summaryText:SetText("没有可显示的副本任务。")
		content:SetHeight(1)
		scroll:SetVerticalScroll(0)
		return
	end

	local count, requiredDone, requiredTotal = 0, 0, 0
	for _, task in ipairs(snapshot.tasks or {}) do
		count = count + 1
		if task.required ~= false then
			requiredTotal = requiredTotal + 1
			if task.status == "completed" or task.status == "superseded"
				or (task.kind == "quest_parent" and (task.status == "active" or task.status == "ready")) then
				requiredDone = requiredDone + 1
			end
		end
	end
	summaryText:SetText(string.format("%s   等级 %s   进度 %d/%d（任务条目 %d）",
		snapshot.dungeon.name or "副本", tostring(snapshot.level or "?"),
		requiredDone, requiredTotal, count))

	local y = -4
	for _, task in ipairs(snapshot.tasks or {}) do
		local prefix = ""
		if task.kind == "prerequisite" or task.kind == "prerequisite_option" then
			local place = task.inside == true and "副本内前置"
				or task.inside == false and "野外前置"
				or "前置·位置未确认"
			if task.required == false then place = place .. "·可选分支" end
			prefix = task.source == "preAny" and ("[" .. place .. "·任选其一] ") or ("[" .. place .. "] ")
		elseif task.kind == "chain_candidate" then
			prefix = "[任务链候选·非必做] "
		elseif task.kind == "quest_parent" then
			prefix = task.required == false and "[父任务候选] " or "[父任务·先接取并保留] "
		elseif task.kind == "follow_up" then
			prefix = task.required == false and "[后续候选] " or "[后续任务] "
		end
		local state = statusText[task.status] or tostring(task.status or "未知")
		local level = task.minLevel and (" · 最低等级 " .. task.minLevel)
			or task.level and (" · 任务等级 " .. task.level) or ""
		local label = prefix .. (task.title or ("任务 " .. task.id)) .. "  ·  " .. state .. level .. "  (#" .. task.id .. ")"
		if task.start and task.start.name then label = label .. "\n接取：" .. task.start.name end
		if task.finish and task.finish.name then label = label .. "\n交付：" .. task.finish.name end
		if type(task.objectiveText) == "string" and task.objectiveText ~= "" then
			label = label .. "\n目标：" .. task.objectiveText
		end
		local row = addRow(label, y)
		y = y - math.max(23, (row:GetStringHeight() or 19) + 4)
	end
	if #(snapshot.unresolved or {}) > 0 then
		y = y - 10
		local row = addRow("数据未解析： " .. table.concat(snapshot.unresolved, ", ")
			.. "（必需任务未解析会阻止完成；任选前置有其他已完成选项时不阻止）", y)
		y = y - math.max(40, (row:GetStringHeight() or 30) + 10)
	end
	content:SetHeight(math.max(1, -y))
	scroll:SetVerticalScroll(0)
end

local refreshButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
refreshButton:SetSize(72, 22)
refreshButton:SetPoint("TOPLEFT", panel, "TOPLEFT", 370, -42)
refreshButton:SetText("刷新")
refreshButton:SetScript("OnClick", function()
	dirty = true
	refresh()
	render()
end)

local resetButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
resetButton:SetSize(92, 22)
resetButton:SetPoint("TOPLEFT", panel, "TOPLEFT", 448, -42)
resetButton:SetText("重置路线")
resetButton:SetScript("OnClick", function()
	DB.activeKey, DB.finished = nil, nil
	dirty = true
	refresh()
	render()
	say("路线选择已重置。")
end)

SLASH_POLESTARDUNGEONROUTE1 = "/pdr"
SlashCmdList.POLESTARDUNGEONROUTE = function(command)
	command = (command or ""):lower()
	if command == "reset" then
		DB.activeKey, DB.finished = nil, nil
		dirty = true
		refresh()
		panel:Show()
		render()
		say("路线选择已重置。")
	elseif command == "refresh" then
		dirty = true
		refresh()
		if panel:IsShown() then render() end
	elseif command == "hide" then
		panel:Hide()
	elseif panel:IsShown() then
		panel:Hide()
	else
		dirty = true
		panel:Show()
		render()
	end
end

events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent", function(self, event)
	dirty = true
	if event == "PLAYER_LOGIN" or event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED"
		or event == "QUEST_TURNED_IN" or event == "QUEST_LOG_UPDATE" or event == "PLAYER_LEVEL_UP"
		or event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_REGEN_ENABLED" then
		refresh()
		if panel:IsShown() then render() end
	end
end)

say("已加载。输入 /pdr 打开副本任务面板，/pdr refresh 刷新，/pdr reset 重置路线。")
