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

local function questState(id, level, minLevel, block)
	local C = ns.Compat
	if C.IsQuestCompleted and C.IsQuestCompleted(id) then return "completed" end
	if C.IsOnQuest and C.IsOnQuest(id) then
		if C.IsQuestReadyForTurnIn and C.IsQuestReadyForTurnIn(id) then return "ready" end
		return "active"
	end
	if block == "level" then return "waiting_level" end
	if block and block ~= "done" then return "blocked_requirement" end
	local player = ns.Lookup and ns.Lookup.PlayerInfo and ns.Lookup.PlayerInfo()
	local required = minLevel or level
	if type(required) == "number" and player and player.level < required then return "waiting_level" end
	return "available"
end

local function factionSide(value)
	if value == "Alliance" then return "A" end
	if value == "Horde" then return "H" end
	return value
end

function DungeonAPI.GetTasks(key)
	local D, C, LK = ns.Dungeons, ns.Codex, ns.Lookup
	if not (D and C and C.Quest and C.FollowUps and LK and LK.QuestBlock) then return nil, "unavailable" end
	local ok, reason = D.Load()
	if not ok then return nil, reason end
	local summary = D.Get(key)
	if not summary then return nil, "unknown" end
	local player = LK.PlayerInfo and LK.PlayerInfo() or (ns.Compat.GetPlayerInfo and ns.Compat.GetPlayerInfo()) or {}
	local side = player.code or factionSide(player.faction)
	if side ~= "A" and side ~= "H" then return nil, "faction" end

	local tasks, byID, queue, unresolved, unresolvedSet = {}, {}, {}, {}, {}
	local function noteUnresolved(id)
		local token = tostring(id)
		if not unresolvedSet[token] then
			unresolvedSet[token] = true
			unresolved[#unresolved + 1] = id
		end
	end

	local function allowed(q, rec)
		local block
		if rec then block = LK.QuestBlock(rec, player) end
		if block == "faction" or block == "race" or block == "class" then return false, block end

		-- Page data predating a Codex record may still carry a class list.
		if not rec and q then
			local who = D.QuestFor(q)
			if who then
				if who.classes and #who.classes > 0 then
					if not player.class then return nil, "class-unknown" end
					local found = false
					for _, value in ipairs(who.classes) do if value == player.class then found = true end end
					if not found then return false, "class" end
				end
				if who.races and #who.races > 0 then
					if not player.race then return nil, "race-unknown" end
					local found = false
					for _, value in ipairs(who.races) do if value == player.race then found = true end end
					if not found then return false, "race" end
				end
			end
		end

		local questFaction = rec and LK.QuestSide and LK.QuestSide(rec) or (q and q.faction)
		questFaction = factionSide(questFaction)
		if questFaction and questFaction ~= "AH" and questFaction ~= side then return false, "faction" end
		if rec and not player.class then
			local who = LK.QuestFor and LK.QuestFor(rec)
			if who and who.classes then return nil, "class-unknown" end
		end
		if rec and not player.race then
			local who = LK.QuestFor and LK.QuestFor(rec)
			if who and who.races then return nil, "race-unknown" end
		end
		return true, block
	end

	local function add(id, kind, source, expand, required, selectedAlternative)
		if type(id) ~= "number" then
			noteUnresolved(id or "invalid-quest-id")
			return nil
		end
		local existing = byID[id]
		if existing then
			if required and existing.status ~= "superseded" then existing.required = true end
			if selectedAlternative then existing.selectedAlternative = true end
			local priority = { prerequisite = 1, follow_up = 2, dungeon = 3 }
			local oldKind = existing.kind
			if (priority[kind] or 0) > (priority[oldKind] or 0) then
				existing.kind, existing.source = kind, source
				if oldKind == "prerequisite" and kind ~= "prerequisite" and existing.processed and not existing.followUpsExpanded then
					queue[#queue + 1] = id
				end
			end
			if expand and not existing.expanded then
				existing.expanded = true
				queue[#queue + 1] = id
			end
			return existing
		end
		local q = D.Quest(key, id)
		local rec = C.Quest(id)
		if not q and not rec then
			noteUnresolved(id)
			return nil
		end
		local isAllowed, block = allowed(q, rec)
		if isAllowed == false then return nil, "excluded" end
		if isAllowed == nil then
			noteUnresolved(id)
			block = "unresolved"
		end
		q = q or { id = id, title = rec.title, level = rec.level, minLevel = rec.minLevel }
		local closedBy = q.closedBy or rec.closedBy or {}
		local superseded = false
		for _, closedID in ipairs(closedBy) do
			if ns.Compat.IsOnQuest(closedID) or ns.Compat.IsQuestCompleted(closedID) then superseded = true; break end
		end
		local item = {
			id = id, title = q.title or rec.title or ("Quest " .. id),
			level = q.level or rec.level, minLevel = q.minLevel or rec.minLevel,
			faction = q.faction or rec.faction, inside = q.inside and true or false,
			kind = kind, source = source, required = required ~= false,
			chain = copy(q.chain or {}), closedBy = copy(closedBy),
			start = copy(q.start), finish = copy(q.finish),
			objectives = copy(q.objectives or rec.objectives or {}),
			prerequisites = {}, prerequisiteGroups = {}, followUps = {},
			block = block, selectedAlternative = false,
		}
		if superseded then item.required, item.status = false, "superseded"
		else item.status = block == "unresolved" and "unresolved" or questState(id, item.level, item.minLevel, block) end
		if rec.direct and item.status ~= "completed" then
			item.status = "unresolved"
			noteUnresolved("direct-quest-state:" .. id)
		end
		byID[id] = item
		tasks[#tasks + 1] = item
		if expand then
			item.expanded = true
			queue[#queue + 1] = id
		end
		return item
	end

	-- For a preAny group, mirror Polestar's own route selection: an already
	-- completed option wins, then one currently held, then the first eligible
	-- option, with a level-gated option retained as a last resort.
	local function chooseAny(ids)
		local options, chosen = {}, nil
		for _, id in ipairs(ids or {}) do
			local rec = C.Quest(id)
			local q = D.Quest(key, id)
			if rec or q then
				local isAllowed, block = allowed(q, rec)
				if isAllowed == nil then
					noteUnresolved(id)
				elseif isAllowed then
					options[#options + 1] = { id = id, rec = rec, q = q, block = block }
					if not chosen and ns.Compat.IsQuestCompleted(id) then chosen = id end
				end
			end
		end
		if not chosen then
			for _, option in ipairs(options) do
				if ns.Compat.IsOnQuest(option.id) then chosen = option.id; break end
			end
		end
		if not chosen then
			for _, option in ipairs(options) do
				if not option.block then chosen = option.id; break end
			end
		end
		if not chosen then
			for _, option in ipairs(options) do
				if option.block == "level" then chosen = option.id; break end
			end
		end
		return options, chosen
	end

	local roots = D.Quests(key, side)
	if #roots == 0 and summary.quests and (summary.quests[side] or 0) > 0 then
		return {
			dungeon = copy(summary), faction = player.faction, level = player.level,
			tasks = {}, unresolved = { "dungeon-page-unavailable:" .. key }, complete = false,
		}
	end
	for _, q in ipairs(roots) do add(q.id, "dungeon", "journal", true, true) end

	local cursor = 1
	while cursor <= #queue do
		if #tasks > 250 then
			noteUnresolved("task-graph-limit")
			break
		end
		local id = queue[cursor]
		cursor = cursor + 1
		local task = byID[id]
		local q = D.Quest(key, id)
		local rec = C.Quest(id)
		task.processed = true
		if not rec then
			noteUnresolved(id)
			task.status = "unresolved"
		else
			-- The journal's chain remains a dungeon-associated task chain.
			for _, child in ipairs(q and q.chain or {}) do
				add(child, "dungeon", "chain", true, true)
			end

			-- Codex.pre is AND: every listed quest is required.
			local preAll = rec.pre or {}
			if #preAll > 0 then
				local group = { mode = "all", ids = {} }
				for _, pre in ipairs(preAll) do
					group.ids[#group.ids + 1] = pre
					local prerequisite = add(pre, "prerequisite", "pre", true, true)
					if not prerequisite then noteUnresolved("inapplicable-prerequisite:" .. id .. ":" .. pre) end
					task.prerequisites[#task.prerequisites + 1] = pre
				end
				task.prerequisiteGroups[#task.prerequisiteGroups + 1] = group
			end

			-- Codex.preAny is OR: show the viable alternatives, but expand and
			-- require only the chosen path. Completing any alternative satisfies it.
			local preAny = rec.preAny or {}
			if #preAny > 0 then
				local options, chosen = chooseAny(preAny)
				local group = { mode = "any", ids = {}, selected = chosen }
				for _, option in ipairs(options) do
					group.ids[#group.ids + 1] = option.id
					local alternative = add(option.id, "prerequisite", "preAny", option.id == chosen, option.id == chosen, option.id == chosen)
					if alternative then alternative.selectedAlternative = option.id == chosen end
					task.prerequisites[#task.prerequisites + 1] = option.id
				end
				if #options == 0 then
					group.unresolved = true
					noteUnresolved("preAny:" .. id)
				elseif not chosen then
					group.blocked = true
					noteUnresolved("preAny:" .. id)
				end
				task.prerequisiteGroups[#task.prerequisiteGroups + 1] = group
			end

			if task.kind ~= "prerequisite" and not task.followUpsExpanded then
				task.followUpsExpanded = true
				for _, follow in ipairs(C.FollowUps(id) or {}) do
					add(follow.id, "follow_up", "codex", true, true)
					task.followUps[#task.followUps + 1] = follow.id
				end
			end
		end
	end

	local allComplete = #unresolved == 0
	for _, task in ipairs(tasks) do
		if task.required and task.status ~= "completed" then allComplete = false end
		for _, group in ipairs(task.prerequisiteGroups) do
			local satisfied = false
			if group.mode == "all" then
				satisfied = true
				for _, dep in ipairs(group.ids) do
					local prerequisite = byID[dep]
					if not prerequisite or (prerequisite.status ~= "completed" and prerequisite.status ~= "superseded") then satisfied = false; break end
				end
			else
				for _, dep in ipairs(group.ids) do
					local prerequisite = byID[dep]
					if ns.Compat.IsQuestCompleted(dep) or (prerequisite and (prerequisite.status == "completed" or prerequisite.status == "superseded")) then
						satisfied = true
						break
					end
				end
			end
			group.satisfied = satisfied
			if not satisfied then
				allComplete = false
				if task.status == "available" then task.status = "blocked_prerequisite" end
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
