local ADDON = ...
local API = Polestar and Polestar.API
if not (API and API.version == 1 and API.Dungeons and API.Dungeons.GetTasks) then return end

PolestarDungeonRouteDB = PolestarDungeonRouteDB or {}
local DB = PolestarDungeonRouteDB
local events = CreateFrame("Frame")
local snapshot, dungeons, message
local dirty, side = true, nil
local UI = Polestar and Polestar.UI
local GF = UI and UI.GuideFrame
if not (GF and GF.Bind and GF.frame == nil) then
	-- The guide frame is built at PLAYER_LOGIN; the public Bind hook attaches
	-- this extension to its live parts without creating another window.
end

local function playerSide()
	local faction = UnitFactionGroup and UnitFactionGroup("player")
	return faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
end
local function hasTasks(d)
	return side and d and d.quests and (d.quests[side] or 0) > 0
end
local function nextDungeon(key)
	local passed = false
	for _, d in ipairs(dungeons or {}) do
		if passed and hasTasks(d) then return d end
		if d.key == key then passed = true end
	end
end
local function chooseInitial()
	if DB.finished then return nil end
	if DB.activeKey then
		for _, d in ipairs(dungeons or {}) do
			if d.key == DB.activeKey and hasTasks(d) then return DB.activeKey end
		end
		DB.activeKey = nil
	end
	local level = UnitLevel and UnitLevel("player") or 1
	local best, bestLevel
	for _, d in ipairs(dungeons or {}) do
		local lv = d.floor or d.minLevel or 1
		if hasTasks(d) and lv <= level and (not bestLevel or lv >= bestLevel) then best, bestLevel = d, lv end
	end
	if best then DB.activeKey = best.key; return best.key end
	for _, d in ipairs(dungeons or {}) do if hasTasks(d) then DB.activeKey = d.key; return d.key end end
end
local currentTask

-- Keep navigation on the active task chain. When that chain unlocks its
-- next required step, move the target forward immediately. In particular,
-- an unlocked step marked inside=true means the chain has reached its
-- dungeon-entry stage: guide to the dungeon entrance instead of continuing
-- to point at the already accepted outdoor quest.
local function chooseTask(result)
	local tasks = result and result.tasks or {}
	local byID, active = {}, {}
	for _, task in ipairs(tasks) do
		byID[task.id] = task
		if task.required and (task.status == "unresolved" or task.status == "missed_parent") then
			return nil
		end
		if task.required and task.dataResolved ~= false
			and (task.status == "active" or task.status == "ready") then
			active[#active + 1] = task
		end
	end

	-- A follow-up is the explicit directed edge in the Codex quest graph.
	-- Only required, resolved, currently available children may take over
	-- navigation; unrelated available quests must not interrupt this chain.
	local chainWaiting = false
	for _, parent in ipairs(active) do
		for _, childID in ipairs(parent.followUps or {}) do
			local child = byID[childID]
			if child and child.required then
				if child.dataResolved ~= false and child.status == "available" then
					return child
				end
				if child.status == "active" or child.status == "ready" then
					return child
				end
				if child.status ~= "completed" and child.status ~= "superseded" then
					chainWaiting = true
				end
			end
		end
	end

	-- A known mandatory successor that is still blocked keeps the chain
	-- locked. If no mandatory successor is linked, an independent available
	-- task in this same dungeon may be handled next.
	if chainWaiting and active[1] then return active[1] end

	-- No active chain is waiting on a prerequisite. Choose a required task
	-- that is genuinely ready, never an optional chain hint.
	for _, task in ipairs(tasks) do
		if task.required and task.dataResolved ~= false and task.status == "available" then
			return task
		end
	end
	return active[1]
end

local function navigateTask(task)
	if not task or not snapshot or not snapshot.dungeon then return end
	local routeID = snapshot.dungeon.key .. ":" .. tostring(task.id)
	if DB.navTaskID == routeID then return end
	local D = Polestar and Polestar.Dungeons
	local ok = false
	-- A ready quest must be handed in before the route advances. Use its
	-- finish location, not the original pickup point; this matters for
	-- dungeon quests that begin outside and are turned in outside as well.
	local point = task.status == "ready" and task.finish or task.start
	local inside = task.status == "ready" and point and point.inside == true
		or task.status ~= "ready" and task.inside == true
	if inside then
		if D and D.GuideTo then ok = D.GuideTo(snapshot.dungeon.key) end
	elseif point and point.map and point.x and point.y then
		if D and D.GuideToPoint then ok = D.GuideToPoint(point, task.title) end
	end
	if ok then DB.navTaskID = routeID end
end

local function refresh()
	dirty = false
	currentTask = nil
	side = playerSide()
	if not side then snapshot, message = nil, "角色阵营尚未读取。"; return end
	if DB.faction and DB.faction ~= side then DB.activeKey, DB.finished = nil, nil end
	DB.faction = side
	local list, why = API.Dungeons.List()
	if not list then snapshot, dungeons, message = nil, nil, "副本数据暂不可用：" .. tostring(why); return end
	dungeons = list
	local key = chooseInitial()
	if not key then
		snapshot = nil
		message = DB.finished and "所有适用副本的关联任务均已完成。路线已结束。"
			or "当前阵营没有可追踪的副本任务。"
		return
	end
	local result, err = API.Dungeons.GetTasks(key)
	if not result then snapshot, message = nil, "无法读取副本任务：" .. tostring(err); return end
	snapshot, message = result, nil
	currentTask = nil
	local finished = {}
	while result and result.complete do
		finished[#finished + 1] = result.dungeon.name
		local following = nextDungeon(key)
		if not following then
			DB.activeKey, DB.finished = nil, true
			message = "所有适用副本的关联任务均已完成。路线已结束，不再推荐其他任务。"
			return
		end
		local nextResult, nextErr = API.Dungeons.GetTasks(following.key)
		if not nextResult then message = "当前副本已完成，下一个副本数据暂不可用：" .. tostring(nextErr); return end
		key, result, snapshot, DB.activeKey = following.key, nextResult, nextResult, following.key
		DB.navTaskID = nil
	end
	currentTask = chooseTask(result)
	navigateTask(currentTask)
	if #finished > 0 and DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage("|cff70c0ffPolestar：|r 已完成 " .. table.concat(finished, "、") .. "，现推荐 " .. snapshot.dungeon.name .. "。")
	end
end

local statusText = {
	completed="已完成", active="已接取", ready="可交付", available="可接取",
	waiting_level="等级不足，等待等级", blocked_prerequisite="等待必需前置任务",
	blocked_parent="先接取父任务并保留在任务日志", missed_parent="父任务已交付，子任务可能已错过",
	blocked_requirement="条件未满足", unresolved="数据待确认", superseded="已被互斥任务关闭",
}
local function taskLabel(t)
	local prefix = ""
	if t.kind == "prerequisite" or t.kind == "prerequisite_option" then
		local place = t.inside == true and "副本内前置" or t.inside == false and "野外前置" or "前置·位置未确认"
		if t.required == false then place = place .. "·可选分支" end
		prefix = "[" .. place .. "] "
	elseif t.kind == "chain_candidate" then prefix = "[任务链候选·非必做] "
	elseif t.kind == "quest_parent" then prefix = t.required == false and "[父任务候选] " or "[父任务·先接取并保留] "
	elseif t.kind == "follow_up" then prefix = t.required == false and "[后续候选] " or "[后续任务] " end
	if currentTask and currentTask.id == t.id then prefix = "[当前导航] " .. prefix end
	local s = prefix .. (t.title or ("任务 " .. tostring(t.id))) .. "  ·  " .. (statusText[t.status] or tostring(t.status or "未知"))
	if t.minLevel then s = s .. " · 最低等级 " .. t.minLevel elseif t.level then s = s .. " · 任务等级 " .. t.level end
	if t.start and t.start.name then s = s .. "\n接取：" .. t.start.name end
	if t.finish and t.finish.name then s = s .. "\n交付：" .. t.finish.name end
	if t.objectiveText and t.objectiveText ~= "" then s = s .. "\n目标：" .. t.objectiveText end
	return s
end

-- Build the class track from Polestar's own class guide registry. The
-- character identity and quest state come from the client, so no per-class
-- import string or manual selector is needed.
local function classTasks()
	local G, E, C = Polestar.Guides, Polestar.Engine, Polestar.Compat
	if not (G and G.List and G.Get and G.GuideMatches and C and C.GetPlayerInfo) then
		return nil, "职业指南索引暂不可用。"
	end
	local ok, player = pcall(C.GetPlayerInfo)
	if not ok or type(player) ~= "table" then return nil, "正在识别角色职业与阵营……" end
	local chosen
	local tabs = E and E.GetTabs and E.GetTabs() or {}
	for _, tab in ipairs(tabs) do
		if tab.category == "Class" then
			local g = G.Get(tab.guideId)
			if g and G.GuideMatches(g, player) and (not E.GetGuideState or E.GetGuideState(g.id) ~= "done") then chosen = g; break end
		end
	end
	if not chosen then
		for _, h in ipairs(G.List()) do
			if h.category == "Class" and G.GuideMatches(h, player) then
				local state = E and E.GetGuideState and E.GetGuideState(h.id)
				if state == "started" then chosen = G.Get(h.id); break end
			end
		end
	end
	if not chosen then
		local ready = Polestar.QoL and Polestar.QoL.ClassQuests and Polestar.QoL.ClassQuests.Ready
		local list = ready and ready() or {}
		for _, h in ipairs(list) do
			local g = G.Get(h.id)
			if g and G.GuideMatches(g, player) then chosen = g; break end
		end
	end
	if not chosen then return {}, "当前角色没有可用的职业任务指南。" end
	local result, seen = {}, {}
	for _, step in ipairs(chosen.steps or {}) do
		if not step.only or G.Matches(step.only, player) then
			for _, goal in ipairs(step.goals or {}) do
				if goal.t == "accept" and type(goal.quest) == "number" and not goal.optional
					and (not goal.only or G.Matches(goal.only, player)) and not seen[goal.quest] then
					seen[goal.quest] = true
					local state = "available"
					if C.IsQuestCompleted and C.IsQuestCompleted(goal.quest) then state = "completed"
					elseif C.IsOnQuest and C.IsOnQuest(goal.quest) then
						state = C.IsQuestReadyForTurnIn and C.IsQuestReadyForTurnIn(goal.quest) and "ready" or "active"
					end
					if state ~= "completed" then
						result[#result + 1] = { id=goal.quest, title=goal.title or goal.questTitle or ("职业任务 "..goal.quest),
							status=state, map=goal.map, x=goal.x, y=goal.y }
					end
				end
			end
		end
	end
	return result, chosen.title or chosen.id
end

local panel, dropdown, scroll, content, summary, rows = nil, nil, nil, nil, nil, {}
local active = false
local function createPanel(parts)
	if panel then return end
	local F, nav, body, foot = parts.F, parts.nav, parts.body, parts.foot
	if not (F and nav and body) then return end
	local W = Polestar.Widgets
	local button = W and W.Button and W.Button(nav, "双主线", function()
		active = not active
		if active then dirty = true; refresh() end
		if GF.Render then GF.Render() end
		if GF.Layout then GF.Layout() end
	end, {width=58,height=22})
	if button then
		button:SetPoint("LEFT", nav.Steps, "RIGHT", 5, 0)
		button:SetFrameLevel(nav:GetFrameLevel()+5)
		nav.psButtons = nav.psButtons or {}
		nav.psButtons[#nav.psButtons+1] = button
		button:SetScript("OnEnter", function(self)
			if W.Tooltip then W.Tooltip(self, "ANCHOR_BOTTOM", "任务路线", {"切换原有指南与副本/职业双主线任务"}) end
		end)
		button:SetScript("OnLeave", function() if W.HideTooltip then W.HideTooltip(button) end end)
	end

	panel = CreateFrame("Frame", nil, F)
	panel:SetFrameLevel(F:GetFrameLevel()+8)
	panel:Hide()
	local bg = panel:CreateTexture(nil,"BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.025,0.035,0.055,0.97)
	local heading = panel:CreateFontString(nil,"OVERLAY","GameFontNormal")
	heading:SetPoint("TOPLEFT",panel,"TOPLEFT",14,-12)
	heading:SetText("双主线任务路线")
	summary = panel:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
	summary:SetPoint("TOPLEFT",heading,"BOTTOMLEFT",0,-8)
	summary:SetPoint("RIGHT",panel,"RIGHT",-12,0)
	summary:SetJustifyH("LEFT")
	summary:SetWordWrap(true)

	dropdown = CreateFrame("Frame", "PolestarDungeonRouteSelect", panel, "UIDropDownMenuTemplate")
	dropdown:SetPoint("TOPLEFT",panel,"TOPLEFT",0,-52)
	UIDropDownMenu_SetWidth(dropdown, 210)
	UIDropDownMenu_SetText(dropdown,"选择副本")
	UIDropDownMenu_Initialize(dropdown,function(self,level)
		if not dungeons then refresh() end
		for _,d in ipairs(dungeons or {}) do
			if hasTasks(d) then
				local info = UIDropDownMenu_CreateInfo()
				info.text = d.name
				info.checked = snapshot and snapshot.dungeon.key == d.key
				info.func = function()
					DB.activeKey, DB.finished, DB.navTaskID, dirty = d.key, nil, nil, true
					refresh()
					UIDropDownMenu_SetText(dropdown,d.name)
					if GF.Layout then GF.Layout() end
					if panel:IsShown() then
						-- Rendering is deferred until the next frame-safe event.
						if panel.psRender then panel.psRender() end
					end
				end
				UIDropDownMenu_AddButton(info,level)
			end
		end
	end)

	local refreshBtn = CreateFrame("Button",nil,panel,"UIPanelButtonTemplate")
	refreshBtn:SetSize(58,22); refreshBtn:SetPoint("TOPRIGHT",panel,"TOPRIGHT",-12,-58); refreshBtn:SetText("刷新")
	local resetBtn = CreateFrame("Button",nil,panel,"UIPanelButtonTemplate")
	resetBtn:SetSize(76,22); resetBtn:SetPoint("RIGHT",refreshBtn,"LEFT",-5,0); resetBtn:SetText("重置")
	refreshBtn:SetScript("OnClick",function() dirty=true; refresh(); if panel.psRender then panel.psRender() end end)
	resetBtn:SetScript("OnClick",function()
		DB.activeKey,DB.finished,DB.navTaskID=nil,nil,nil; dirty=true; refresh()
		if panel.psRender then panel.psRender() end
	end)

	scroll = CreateFrame("ScrollFrame",nil,panel,"UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT",panel,"TOPLEFT",12,-91)
	scroll:SetPoint("BOTTOMRIGHT",panel,"BOTTOMRIGHT",-30,10)
	content = CreateFrame("Frame",nil,scroll)
	content:SetSize(420,1)
	scroll:SetScrollChild(content)

	local function render()
		if not panel or not panel:IsShown() then return end
		if dirty then refresh() end
		for _,r in ipairs(rows) do r:Hide() end
		local y=-2
		local function line(index, value, indent)
			local r=rows[index]
			if not r then
				r=content:CreateFontString(nil,"ARTWORK","GameFontHighlightSmall")
				r:SetWidth(450); r:SetJustifyH("LEFT"); r:SetWordWrap(true); rows[index]=r
			end
			r:ClearAllPoints(); r:SetPoint("TOPLEFT",content,"TOPLEFT",indent or 5,y)
			r:SetText(value); r:Show()
			y=y-math.max(22,(r:GetStringHeight() or 18)+6)
		end
		line(1, "|cffffd36a副本任务主线|r", 5)
		if snapshot then
			local total,done,count=0,0,0
			for _,t in ipairs(snapshot.tasks or {}) do
				count=count+1
				if t.required~=false then
					total=total+1
					if t.status=="completed" or t.status=="superseded" or (t.kind=="quest_parent" and (t.status=="active" or t.status=="ready")) then done=done+1 end
				end
			end
			line(2,string.format("%s · %s阵营 · 等级 %s · 必需任务 %d/%d（共 %d 项）",
				snapshot.dungeon.name or "副本",side=="A" and "联盟" or "部落",tostring(snapshot.level or "?"),done,total,count),5)
			UIDropDownMenu_SetText(dropdown,snapshot.dungeon.name or "选择副本")
			for i,t in ipairs(snapshot.tasks or {}) do line(2+i,taskLabel(t),12) end
			if #(snapshot.unresolved or {})>0 then
				line(3+#snapshot.tasks,"待确认数据："..table.concat(snapshot.unresolved,", ").."（必需任务未解析会阻止路线推进）",12)
			end
		else
			line(2,message or "当前没有可追踪的副本任务。",12)
		end
		local classList, classTitle = classTasks()
		y=y-8
		line(1000,"|cffffd36a职业任务主线|r",5)
		if classList and #classList>0 then
			line(1001,(type(classTitle)=="string" and classTitle or "当前职业").." · 待完成 "..#classList.." 项",5)
			for i,t in ipairs(classList) do
				local textValue=(t.title or ("任务 "..t.id)).." · "..(statusText[t.status] or t.status)
				line(1001+i,textValue,12)
			end
		elseif classList then
			line(1002,classTitle or "当前没有待完成的职业任务。",12)
		else
			line(1002,classTitle or "职业任务数据暂不可用。",12)
		end
		content:SetHeight(math.max(1,-y))
		scroll:SetVerticalScroll(0)
	end
	panel.psRender=render
	GF.DungeonRoute = {
		Active=function() return active end,
		Refresh=function() dirty=true; refresh(); render() end,
	}
	local oldLayout=GF.Layout
	if oldLayout then
		GF.Layout=function(...)
			oldLayout(...)
			if active and panel then
				F:SetHeight(math.max(F:GetHeight(),520))
				panel:ClearAllPoints()
				panel:SetPoint("TOPLEFT",nav,"BOTTOMLEFT",0,-2)
				if foot and foot:IsShown() then panel:SetPoint("BOTTOMLEFT",foot,"TOPLEFT",0,0)
				else panel:SetPoint("BOTTOMLEFT",F,"BOTTOMLEFT",0,8) end
				panel:SetPoint("RIGHT",F,"RIGHT",0,0)
				panel:Show()
				render()
			elseif panel then panel:Hide() end
		end
	end
end

if GF and GF.Bind and Polestar.OnInit then
	-- GuideFrame builds during Polestar's init callback. Register after that
	-- callback so the live frame parts exist when Bind first runs.
	Polestar.OnInit(function()
		GF.Bind(function(parts)
			if not parts.F then return end
			createPanel(parts)
		end)
	end)
end

events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:SetScript("OnEvent",function()
	dirty=true
	if active then refresh(); if panel and panel.psRender then panel.psRender() end end
end)
