-- Polestar.API: what other addons may build on (docs/API.md). Every call that
-- doc lists keeps its arguments, returns and messages while API.version stays
-- the same; a release that changes one in a way that breaks a caller raises
-- the version by one. The calls it lists outside this table keep their places
-- (Polestar.Lookup.RegisterPlanner, Polestar.RegisterGuide, ...), and the
-- test that pins them all is forge-addontest's api.rs.
--
--   API.version -> 1
--   API.ReplaceSteps(guideId, steps) -> true | false, reason
--       a registered guide takes `steps` in place and for the session: same
--       id, same tab, the player's place, done steps and skips kept
--       (Engine.ReplaceSteps). Refused from inside a Polestar message
--       handler ("busy"): the GUIDE_CHANGED it fires would call it again.

local ADDON, ns = ...

local API = { version = 1 }
ns.API = API

function API.ReplaceSteps(guideId, steps)
	if ns.Dispatching() then return false, "busy" end
	return ns.Engine.ReplaceSteps(guideId, steps)
end


-- Stable, read-only facade for companion addons that need Polestar's dungeon
-- journal. The journal itself and its load-on-demand Codex remain private.
local DungeonAPI = {}
API.Dungeons = DungeonAPI

local function copy(value, seen)
	if type(value) ~= "table" then return value end
	seen = seen or {}
	if seen[value] then return nil end
	seen[value] = true
	local out = {}
	for k, v in pairs(value) do
		local ck = copy(k, seen)
		local cv = copy(v, seen)
		if ck ~= nil and cv ~= nil then out[ck] = cv end
	end
	seen[value] = nil
	return out
end

function DungeonAPI.List()
	local D = ns.Dungeons
	if not (D and D.Load) then return nil, "unavailable" end
	local ok, reason = D.Load()
	if not ok then return nil, reason end
	return copy(D.List())
end

local function factionCode(faction)
	if faction == "Alliance" then return "A" end
	if faction == "Horde" then return "H" end
	return nil
end

local function questState(id, level, minLevel)
	local C = ns.Compat
	if C.IsQuestCompleted and C.IsQuestCompleted(id) then return "completed" end
	if C.IsOnQuest and C.IsOnQuest(id) then
		if C.IsQuestReadyForTurnIn and C.IsQuestReadyForTurnIn(id) then return "ready" end
		return "active"
	end
	local player = C.GetPlayerInfo and C.GetPlayerInfo()
	local required = minLevel or level
	if type(required) == "number" and player and player.level < required then return "waiting_level" end
	return "available"
end

function DungeonAPI.GetTasks(key)
	local D, C = ns.Dungeons, ns.Codex
	if not (D and C and C.Quest) then return nil, "unavailable" end
	local ok, reason = D.Load()
	if not ok then return nil, reason end
	local summary = D.Get(key)
	if not summary then return nil, "unknown" end
	local player = ns.Compat.GetPlayerInfo and ns.Compat.GetPlayerInfo() or {}
	local side = factionCode(player.faction)
	if not side then return nil, "faction" end

	local tasks, byID, queue, unresolved = {}, {}, {}, {}
	local function add(id, kind, source)
		if type(id) ~= "number" or byID[id] then return end
		local q = D.Quest(key, id)
		local rec = C.Quest(id)
		if not q and not rec then
			unresolved[#unresolved + 1] = id
			return
		end
		q = q or { id = id, title = rec.title, level = rec.level, minLevel = rec.minLevel }
		local who, why = D.QuestFor(q)
		if why == "class" or why == "race" then return end
		if who and not why then
			local classOK, raceOK = true, true
			if who.classes and #who.classes > 0 then
				classOK = false
				for _, v in ipairs(who.classes) do if v == player.class then classOK = true end end
			end
			if who.races and #who.races > 0 then
				raceOK = false
				for _, v in ipairs(who.races) do if v == player.race then raceOK = true end end
			end
			if not classOK or not raceOK then return end
		end
		if (q.faction or rec.faction) and (q.faction or rec.faction) ~= side then return end
		local item = {
			id = id, title = q.title or rec.title or ("Quest " .. id),
			level = q.level or rec.level, minLevel = q.minLevel or rec.minLevel,
			faction = q.faction or rec.faction, inside = q.inside and true or false,
			kind = kind, source = source, chain = copy(q.chain or {}),
			closedBy = copy(q.closedBy or rec.closedBy or {}),
			start = copy(q.start), finish = copy(q.finish),
			objectives = copy(q.objectives or {}),
			prerequisites = {}, followUps = {},
		}
		item.status = questState(id, item.level, item.minLevel)
		byID[id] = item
		tasks[#tasks + 1] = item
		queue[#queue + 1] = id
	end

	local roots = D.Quests(key, side)
	if #roots == 0 and summary.quests and (summary.quests[side] or 0) > 0 then
		return { dungeon = copy(summary), faction = player.faction, level = player.level,
			tasks = {}, unresolved = { "dungeon-page-unavailable:" .. key }, complete = false }
	end
	for _, q in ipairs(roots) do add(q.id, "dungeon", "journal") end
	local cursor = 1
	while cursor <= #queue do
		local id = queue[cursor]
		cursor = cursor + 1
		local q = D.Quest(key, id)
		for _, child in ipairs(q and q.chain or {}) do add(child, "dungeon", "chain") end
		local rec = C.Quest(id)
		if not rec then
			unresolved[#unresolved + 1] = id
		else
			for _, pre in ipairs(rec.pre or {}) do
				add(pre, "prerequisite", "pre")
				local parent = byID[id]
				if parent then parent.prerequisites[#parent.prerequisites + 1] = pre end
			end
			for _, pre in ipairs(rec.preAny or {}) do
				add(pre, "prerequisite", "preAny")
				local parent = byID[id]
				if parent then parent.prerequisites[#parent.prerequisites + 1] = pre end
			end
			for _, follow in ipairs(C.FollowUps(id) or {}) do
				add(follow.id, "follow_up", "codex")
				local parent = byID[id]
				if parent then parent.followUps[#parent.followUps + 1] = follow.id end
			end
		end
	end

	local allComplete = #unresolved == 0
	for _, task in ipairs(tasks) do
		if task.status ~= "completed" then allComplete = false end
		for _, dep in ipairs(task.prerequisites) do
			local prerequisite = byID[dep]
			if not prerequisite then
				allComplete = false
				task.status = "unresolved"
			elseif prerequisite.status ~= "completed" and task.status ~= "completed" and task.status ~= "active" and task.status ~= "ready" then
				task.status = "blocked_prerequisite"
			end
		end
	end
	table.sort(tasks, function(a, b)
		local la, lb = a.level or 999, b.level or 999
		if la ~= lb then return la < lb end
		return a.id < b.id
	end)
	return {
		dungeon = copy(summary), faction = player.faction, level = player.level,
		tasks = tasks, unresolved = unresolved, complete = allComplete,
	}
end
