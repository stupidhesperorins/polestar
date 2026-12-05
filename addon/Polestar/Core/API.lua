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
--   API.Dungeons.List() -> summaries | nil, reason
--   API.Dungeons.GetTasks(key) -> snapshot | nil, reason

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
		local ck, cv = copy(k, seen), copy(v, seen)
		if ck ~= nil and cv ~= nil then out[ck] = cv end
	end
	seen[value] = nil
	return out
end

function DungeonAPI.List()
	local D = ns.Dungeons
	if not (D and D.Load and D.List) then return nil, "unavailable" end
	local ok, reason = D.Load()
	if not ok then return nil, reason end
	return copy(D.List())
end

local function factionCode(faction)
	if faction == "Alliance" then return "A" end
	if faction == "Horde" then return "H" end
	return nil
end

local function hasQuestRecord(rec)
	-- Codex.Quest also returns a name-only placeholder when a record is absent.
	-- Older packs may predate preAny; a real record still has its pre array.
	return type(rec) == "table" and type(rec.pre) == "table"
end

local function hasID(list, id)
	for _, value in ipairs(list or {}) do
		if value == id then return true end
	end
	return false
end

local function questState(id, level, minLevel, closedBy)
	local C = ns.Compat
	if C.IsQuestCompleted and C.IsQuestCompleted(id) then return "completed" end
	if C.IsOnQuest and C.IsOnQuest(id) then
		if C.IsQuestReadyForTurnIn and C.IsQuestReadyForTurnIn(id) then return "ready" end
		return "active"
	end
	for _, closingQuest in ipairs(closedBy or {}) do
		if (C.IsQuestCompleted and C.IsQuestCompleted(closingQuest))
			or (C.IsOnQuest and C.IsOnQuest(closingQuest)) then
			return "superseded"
		end
	end
	local player = C.GetPlayerInfo and C.GetPlayerInfo()
	-- Quest level is a difficulty label, not an acceptance gate. Only
	-- Codex/Journal minLevel is authoritative enough to show a level wait.
	local required = minLevel
	if type(required) == "number" and player and player.level < required then return "waiting_level" end
	return "available"
end

function DungeonAPI.GetTasks(key)
	local D, C = ns.Dungeons, ns.Codex
	if not (D and D.Load and D.Get and D.Quests and D.Quest and D.QuestFor
		and C and C.Quest and C.FollowUps) then
		return nil, "unavailable"
	end
	local ok, reason = D.Load()
	if not ok then return nil, reason end
	local summary = D.Get(key)
	if not summary then return nil, "unknown" end
	local player = ns.Compat.GetPlayerInfo and ns.Compat.GetPlayerInfo() or {}
	local side = factionCode(player.faction)
	if not side then return nil, "faction" end

	local tasks, byID, queue, unresolved, unresolvedSet = {}, {}, {}, {}, {}
	local hasBlockingUnresolved = false
	local function noteUnresolved(id, required)
		local label = tostring(id)
		if not unresolvedSet[label] then
			unresolvedSet[label] = true
			unresolved[#unresolved + 1] = label
		end
		if required then hasBlockingUnresolved = true end
	end

	local function add(id, kind, source, required)
		if type(id) ~= "number" then
			noteUnresolved("invalid-quest-id", required)
			return nil
		end
		local existing = byID[id]
		if existing then
			if required and not existing.required then
				existing.required = true
				if not existing.dataResolved then noteUnresolved("quest-record:" .. id, true) end
				existing.kind = kind
				existing.source = source
				queue[#queue + 1] = id
			elseif existing.kind == "chain_candidate" and kind ~= "chain_candidate" then
				existing.kind = kind
				existing.source = source
			end
			return existing
		end

		local journalQuest, rec = D.Quest(key, id), C.Quest(id)
		local q = journalQuest
		local fullRecord = hasQuestRecord(rec)
		if not q and not fullRecord then
			noteUnresolved(id, required)
			local unresolved = {
				id = id, title = type(rec) == "table" and (rec.title or rec.name) or nil,
				kind = kind, source = source, required = required and true or false,
				inside = nil, dataResolved = false, status = "unresolved",
				chain = {}, closedBy = {}, prerequisites = {}, prerequisiteAny = {},
				parents = {}, followUps = {}, objectives = {},
			}
			unresolved.title = unresolved.title or ("Quest " .. id)
			byID[id] = unresolved
			tasks[#tasks + 1] = unresolved
			return unresolved, "missing"
		end
		q = q or { id = id, title = rec.title, level = rec.level, minLevel = rec.minLevel }
		local who, why = D.QuestFor(q)
		if why == "class" or why == "race" then return nil, "excluded" end
		-- The journal page can retain a class list even when an older Codex
		-- pack only has a name placeholder and cannot answer QuestFor.
		if type(q.classes) == "table" and #q.classes > 0 then
			if not player.class then
				noteUnresolved("player-class-unavailable", required)
				return nil, "unresolved"
			end
			local allowed = false
			for _, class in ipairs(q.classes) do if class == player.class then allowed = true end end
			if not allowed then return nil, "excluded" end
		end
		if who and not why then
			local classOK, raceOK = true, true
			if who.classes and #who.classes > 0 then
				if not player.class then
					noteUnresolved("player-class-unavailable", required)
					return nil, "unresolved"
				end
				classOK = false
				for _, v in ipairs(who.classes) do if v == player.class then classOK = true end end
			end
			if who.races and #who.races > 0 then
				if not player.race then
					noteUnresolved("player-race-unavailable", required)
					return nil, "unresolved"
				end
				raceOK = false
				for _, v in ipairs(who.races) do if v == player.race then raceOK = true end end
			end
			if not classOK or not raceOK then return nil, "excluded" end
		end
		local questFaction = q.faction or (fullRecord and rec.faction)
		if questFaction and questFaction ~= side then return nil, "excluded" end
		local taskStart, taskFinish = journalQuest and q.start or nil, journalQuest and q.finish or nil
		local startIDs = fullRecord and rec.start or nil
		local finishIDs = fullRecord and rec["end"] or nil
		local objectiveQuest = q
		-- Codex-only quest records use { type, count, text }; dungeon journal
		-- records use { k, n, name }. Normalize the former to the latter.
		if fullRecord and not journalQuest and type(rec.objectives) == "table" then
			objectiveQuest = copy(q)
			objectiveQuest.objectives = {}
			for _, objective in ipairs(rec.objectives) do
				objectiveQuest.objectives[#objectiveQuest.objectives + 1] = {
					k = objective.type, id = objective.id, n = objective.count, name = objective.text,
				}
			end
		elseif fullRecord and (type(q.objectives) ~= "table" or #q.objectives == 0)
			and type(rec.objectives) == "table" and #rec.objectives > 0 then
			objectiveQuest = copy(q)
			objectiveQuest.objectives = {}
			for _, objective in ipairs(rec.objectives) do
				objectiveQuest.objectives[#objectiveQuest.objectives + 1] = {
					k = objective.type, id = objective.id, n = objective.count, name = objective.text,
				}
			end
		end
		local objectiveText = D.ObjectiveText and D.ObjectiveText(objectiveQuest) or nil
		if not objectiveText and fullRecord and type(rec.objectives) == "table" then
			local lines = {}
			for _, objective in ipairs(rec.objectives) do
				if type(objective.text) == "string" and objective.text ~= "" then
					lines[#lines + 1] = objective.text
				end
			end
			if #lines > 0 then objectiveText = table.concat(lines, "\n") end
		end

		local closedBy = q.closedBy
		if (type(closedBy) ~= "table" or #closedBy == 0) and fullRecord then closedBy = rec.closedBy end
		local inside
		if journalQuest then inside = q.inside and true or false end
		local item = {
			id = id, title = q.title or (fullRecord and rec.title) or ("Quest " .. id),
			level = q.level or (fullRecord and rec.level),
			minLevel = q.minLevel or (fullRecord and rec.minLevel),
			faction = questFaction, inside = inside,
			kind = kind, source = source, required = required and true or false,
			chain = copy(q.chain or {}), closedBy = copy(closedBy or {}),
			start = copy(taskStart),
			finish = copy(taskFinish),
			startIDs = copy(startIDs),
			finishIDs = copy(finishIDs),
			objectives = copy(objectiveQuest.objectives or {}),
			objectiveText = objectiveText,
			prerequisites = {}, prerequisiteAny = {}, parents = {}, followUps = {},
			dataResolved = fullRecord,
			status = fullRecord and questState(id, q.level or rec.level, q.minLevel or rec.minLevel, closedBy) or "unresolved",
		}
		byID[id] = item
		tasks[#tasks + 1] = item
		queue[#queue + 1] = id
		if not fullRecord then noteUnresolved("quest-record:" .. id, required) end
		return item
	end

	local roots = D.Quests(key, side)
	if #roots == 0 and summary.quests and (summary.quests[side] or 0) > 0 then
		return {
			dungeon = copy(summary), faction = player.faction, level = player.level,
			tasks = {}, unresolved = { "dungeon-page-unavailable:" .. key }, complete = false,
		}
	end
	for _, q in ipairs(roots) do add(q.id, "dungeon", "journal", true) end

	-- Process every discovered quest once as optional and again if a later
	-- dependency proves it mandatory. This preserves the transitive graph.
	local expandedRequired = {}
	local cursor = 1
	while cursor <= #queue do
		local id = queue[cursor]
		cursor = cursor + 1
		local item = byID[id]
		if item and (expandedRequired[id] == nil or (item.required and expandedRequired[id] ~= "required")) then
			expandedRequired[id] = item.required and "required" or true
			local q, rec = D.Quest(key, id), C.Quest(id)
			-- The journal's explicit chain remains useful even if the Codex
			-- quest record is missing; keep every known linked quest visible.
			-- The journal chain is a capped list of prerequisites, breadcrumbs
			-- and any-of alternatives. Keep its entries visible as candidates;
			-- Codex pre/preAny below identifies which ones actually block.
			for _, child in ipairs(q and q.chain or {}) do
				add(child, "chain_candidate", "journal_chain", false)
			end
			if not hasQuestRecord(rec) then
				if item.required then noteUnresolved("quest-record:" .. id, true) end
				item.dataResolved = false
				item.status = "unresolved"
			else
				item.prerequisiteAny = {}
				for _, pre in ipairs(rec.pre or {}) do
					local dependency, why = add(pre, "prerequisite", "pre", item.required)
					if dependency then
						local found = false
						for _, prev in ipairs(item.prerequisites) do if prev == pre then found = true end end
						if not found then item.prerequisites[#item.prerequisites + 1] = pre end
					elseif item.required then
						noteUnresolved(why == "excluded" and ("excluded-prerequisite:" .. pre) or pre, true)
						if item.status ~= "active" and item.status ~= "ready" and item.status ~= "completed" then
							item.status = "unresolved"
						end
					end
				end
				local anyGroup = {}
				local anyCandidates = rec.preAny or {}
				for _, pre in ipairs(anyCandidates) do
					local dependency, why = add(pre, "prerequisite_option", "preAny", false)
					if why ~= "excluded" then anyGroup[#anyGroup + 1] = pre end
					if not dependency and why ~= "excluded" then noteUnresolved(pre, false) end
				end
				if #anyGroup > 0 then
					item.prerequisiteAny[#item.prerequisiteAny + 1] = anyGroup
				elseif #anyCandidates > 0 and item.required then
					noteUnresolved("no-eligible-preAny-alternative:" .. id, true)
					if item.status ~= "active" and item.status ~= "ready" and item.status ~= "completed" then
						item.status = "unresolved"
					end
				end
				local parentID = tonumber(rec.parent)
				if parentID and parentID > 0 then
					local childTaken = item.status == "active" or item.status == "ready"
						or item.status == "completed" or item.status == "superseded"
					local parent, why = add(parentID, "quest_parent", "parent", item.required and not childTaken)
					if parent then
						local found = false
						for _, prev in ipairs(item.parents) do if prev == parentID then found = true end end
						if not found then item.parents[#item.parents + 1] = parentID end
					elseif item.required and not childTaken then
						noteUnresolved(why == "excluded" and ("excluded-parent:" .. parentID) or parentID, true)
						if item.status ~= "active" and item.status ~= "ready" and item.status ~= "completed" then
							item.status = "unresolved"
						end
					end
				end
			end
			-- FollowUps is indexed from the child quests' prerequisite fields.
			-- Only expand descendants of tasks that are themselves required;
			-- this avoids pulling in whole optional branches from a breadcrumb.
			if item.required then
				for _, follow in ipairs(C.FollowUps(id) or {}) do
					-- FollowUps combines all-of and any-of links. A child is a
					-- requirement only when its mandatory pre names this task;
					-- preAny-only children remain visible optional candidates.
					local followRequired = hasID(follow.pre, id)
					local child = add(follow.id, "follow_up", "codex", followRequired)
					if child then
						local found = false
						for _, prev in ipairs(item.followUps) do if prev == follow.id then found = true end end
						if not found then item.followUps[#item.followUps + 1] = follow.id end
					end
				end
			end
		end
	end

	local allComplete = not hasBlockingUnresolved
	for _, task in ipairs(tasks) do
		if task.required then
			local taskResolved
			if task.kind == "quest_parent" then
				taskResolved = task.status == "active" or task.status == "ready"
				if not taskResolved then
					for _, child in ipairs(tasks) do
						if hasID(child.parents, task.id)
							and (child.status == "active" or child.status == "ready"
								or child.status == "completed" or child.status == "superseded") then
							taskResolved = true
							break
						end
					end
				end
			else
				taskResolved = task.status == "completed" or task.status == "superseded"
			end
			if not taskResolved or not task.dataResolved then allComplete = false end
			for _, dep in ipairs(task.prerequisites) do
				local prerequisite = byID[dep]
				if not prerequisite or (prerequisite.status ~= "completed" and prerequisite.status ~= "superseded") or not prerequisite.dataResolved then
					allComplete = false
					if task.status ~= "completed" and task.status ~= "active" and task.status ~= "ready" then
						task.status = prerequisite and "blocked_prerequisite" or "unresolved"
					end
				end
			end
			for _, group in ipairs(task.prerequisiteAny) do
				local satisfied = false
				for _, dep in ipairs(group) do
					local prerequisite = byID[dep]
					if prerequisite and prerequisite.status == "completed" and prerequisite.dataResolved then
						satisfied = true
						break
					end
				end
				if not satisfied then
					allComplete = false
					if task.status ~= "completed" and task.status ~= "active" and task.status ~= "ready" then
						task.status = "blocked_prerequisite"
					end
				end
			end
			for _, parentID in ipairs(task.parents) do
				local parent = byID[parentID]
				local childTaken = task.status == "active" or task.status == "ready"
					or task.status == "completed" or task.status == "superseded"
				local parentInLog = parent and (parent.status == "active" or parent.status == "ready")
				if not parent then
					if not childTaken then
						allComplete = false
						task.status = "unresolved"
					end
				elseif not parentInLog and not childTaken then
					allComplete = false
					if parent.status == "completed" or parent.status == "superseded" then
						task.status = "missed_parent"
					else
						task.status = "blocked_parent"
					end
				end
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
