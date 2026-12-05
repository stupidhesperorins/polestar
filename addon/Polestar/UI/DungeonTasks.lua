-- The dungeon-only task mode: a focused view in the guide hub, backed by
-- Polestar's dungeon journal and its existing pickup/hand-in planners.
local ADDON, ns = ...
local UI, W = ns.UI, ns.Widgets
local L = ns.L
local DT = {}
UI.DungeonTasks = DT

local root, body, title, summary, status, pick, hand, entrance
local selected


local function D() return ns.Dungeons end
local function player()
	local C = ns.Compat
	local ok, p = pcall(C and C.GetPlayerInfo or function() return nil end)
	return ok and type(p) == "table" and p or {}
end
local function faction()
	local f = player().faction
	if f == "Alliance" or f == "A" then return "A" end
	if f == "Horde" or f == "H" then return "H" end
	return nil
end
local function questState(id)
	local C = ns.Compat
	if C.IsQuestCompleted(id) then return "done" end
	if C.IsOnQuest(id) then
		if C.IsQuestReadyForTurnIn(id) then return "turnin" end
		return "active"
	end
	return "open"
end
local function dungeonQuests(key)
	local Dg = D()
	local all = Dg.Quests(key, faction())
	local seen, out = {}, {}
	local function add(q)
		if type(q) ~= "table" or not q.id or seen[q.id] then return end
		seen[q.id] = true
		out[#out + 1] = q
		-- Page quests carry the complete follow-up chain as IDs. Walk it
		-- recursively so follow-ups several steps beyond the first are kept.
		for _, id in ipairs(q.chain or {}) do add(Dg.Quest(key, id)) end
	end
	for _, q in ipairs(all or {}) do add(q) end
	table.sort(out, function(a,b)
		if (a.minLevel or a.level or 0) ~= (b.minLevel or b.level or 0) then
			return (a.minLevel or a.level or 0) < (b.minLevel or b.level or 0)
		end
		return (a.title or "") < (b.title or "")
	end)
	return out
end
local function counts(key)
	local q = dungeonQuests(key)
	local n = { done = 0, active = 0, turnin = 0, open = 0, total = #q }
	for _, v in ipairs(q) do n[questState(v.id)] = n[questState(v.id)] + 1 end
	return n
end
local function suggestedDungeon(list)
	local level = tonumber(player().level) or 1
	local best, distance
	for _, d in ipairs(list) do
		if d.kind == "dungeon" then
			local lo, hi = d.minLevel or 1, d.maxLevel or d.minLevel or 1
			local gap = level < lo and lo - level or level > hi and level - hi or 0
			if not best or gap < distance or (gap == distance and (d.minLevel or 1) < (best.minLevel or 1)) then
				best, distance = d, gap
			end
		end
	end
	return best and best.key
end
local function makeRow(parent, i)
	local b = CreateFrame("Button", nil, parent)
	b:SetHeight(34)
	b:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -((i-1)*34))
	b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -12, -((i-1)*34))
	b.Text = W.Text(b, "body", "text")
	b.Text:SetPoint("LEFT", b, "LEFT", 8, 0)
	b.Count = W.Text(b, "small", "textMuted")
	b.Count:SetPoint("RIGHT", b, "RIGHT", -8, 0)
	b:SetScript("OnClick", function(self)
		selected = self.psKey
		DT.Render()
	end)
	return b
end
local function make(parent)
	if root then return end
	root = CreateFrame("Frame", nil, parent)
	root:SetAllPoints(parent)
	body = CreateFrame("Frame", nil, root)
	body:SetPoint("TOPLEFT", root, "TOPLEFT", 12, -8)
	body:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -12, 8)
	title = W.Text(body, "hero", "text")
	title:SetPoint("TOPLEFT", body, "TOPLEFT", 16, -22)
	summary = W.Text(body, "body", "textDim")
	summary:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
	summary:SetWidth(600)
	summary:SetWordWrap(true)
	status = W.Text(body, "note", "text")
	status:SetPoint("TOPLEFT", summary, "BOTTOMLEFT", 0, -22)
	status:SetWidth(620)
	status:SetWordWrap(true)
	pick = W.Button(body, "开始当前副本任务", function()
		if selected and D() then D().PickUp(selected) end
	end, { primary = true, height = 30 })
	pick:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -24)
	hand = W.Button(body, L["Hand in the quests"], function()
		if selected and D() then D().HandIn(selected) end
	end, { height = 30 })
	hand:SetPoint("LEFT", pick, "RIGHT", 8, 0)
	entrance = W.Button(body, L["Guide me to the entrance"], function()
		if selected and D() then D().GuideTo(selected) end
	end, { height = 30 })
	entrance:SetPoint("LEFT", hand, "RIGHT", 8, 0)
end

function DT.Build(parent)
	make(parent)
end

function DT.Nav()
	local Dg = D()
	if not (Dg and Dg.Load()) then return {}, nil end
	local out = {}
	for _, d in ipairs(Dg.List()) do
		if d.kind == "dungeon" then
			local c = counts(d.key)
			out[#out + 1] = { key = d.key, label = d.name, icon = "icon-dungeon",
				count = c.total }
		end
	end
	if not selected then selected = suggestedDungeon(Dg.List()) end
	return out, selected
end
function DT.SetSelected(key) selected = key; DT.Render() end

function DT.Render()
	if not root then return end
	local Dg = D()
	if not (Dg and Dg.Load()) then
		title:SetText(L["Dungeon data unavailable"])
		summary:SetText(L["Load the Polestar dungeon data pack, then reopen this page."])
		status:SetText("")
		pick:Hide(); hand:Hide(); entrance:Hide()
		return
	end
	local entries = Dg.List()
	local found
	for _, d in ipairs(entries) do if d.key == selected then found = d; break end end
	if not found then
		title:SetText(L["Select a dungeon"])
		summary:SetText(L["Choose a dungeon from the list."])
		status:SetText("")
		pick:Hide(); hand:Hide(); entrance:Hide()
		return
	end
	local p, c = player(), counts(selected)
	title:SetText(found.name)
	summary:SetText(string.format("%s  ·  %s  ·  %s",
		UI.LevelRange(found.minLevel, found.maxLevel) or L["Level unknown"],
		p.faction or L["Faction unknown"],
		string.format(L["%d quests"], c.total)))
	local lines = {
		(c.total > 0 and c.done == c.total) and "该副本关联任务已全部完成。副本任务模式已停止自动推进。" or "当前副本尚有任务未完成；完成前不会自动切换到其他副本。",
		string.format(L["Completed: %d"], c.done),
		string.format(L["In progress: %d"], c.active),
		string.format(L["Ready to turn in: %d"], c.turnin),
		string.format(L["Not yet accepted: %d"], c.open),
		"",
		L["Quest status is read from the character's quest log and completion history."],
		"野外前置和等级未开放的后续任务不会自动视为完成。",
	}
	for _, q in ipairs(dungeonQuests(selected)) do
		local s = questState(q.id)
		local label = s == "done" and L["Completed"] or s == "active" and L["In progress"] or s == "turnin" and L["Ready to turn in"] or L["Not accepted"]
		local kind = q.inside and "副本内任务" or "野外前置/后续"
		lines[#lines + 1] = (q.title or ("任务 " .. q.id)) .. "  —  " .. label .. "  ·  " .. kind
	end
	status:SetText(table.concat(lines, "\n"))
	pick:Show(); hand:Show(); entrance:Show()
end

function DT.Open(key)
	selected = key
	local P = UI.Picker
	if P and P.ShowSection then P.ShowSection("DungeonTasks") end
end

local function changed()
	if root and root:IsVisible() then
		local P = UI.Picker
		if P and P.Section and P.Section() == "DungeonTasks" and P.Render then P.Render() else DT.Render() end
	end
end
for _, ev in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP" }) do
	ns.RegisterEvent(ev, changed)
end
ns.On("CODEX_LOADED", changed)
ns.On("NAMES_LOADED", changed)
if UI.RegisterSection then
	UI.RegisterSection({
		key = "DungeonTasks", label = L["仅做副本任务"], icon = "icon-dungeon", order = 11,
		build = DT.Build, render = DT.Render, nav = DT.Nav, onNav = DT.SetSelected,
		searchPlaceholder = L["Search dungeons"],
	})
end
