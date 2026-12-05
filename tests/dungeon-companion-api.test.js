'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

test('public dungeon API returns detached tasks and never completes unresolved work', () => {
	const [out] = runAddon({
		addons: ['Polestar'],
		login: true,
		script: `
local D = Polestar.Dungeons
local C = Polestar.Codex
local completed = { [100] = true }
D.Load = function() return true end
D.List = function() return { { key = "test-dungeon", name = "Test Dungeon", quests = { A = 1, H = 0 } } } end
D.Get = function(key) return key == "test-dungeon" and { key = key, name = "Test Dungeon", minLevel = 10 } end
D.Quests = function() return { { id = 100, title = "Dungeon Quest", level = 12, minLevel = 10, faction = "A", chain = { 101 } } } end
D.Quest = function(_, id)
	if id == 100 then return { id = 100, title = "Dungeon Quest", level = 12, faction = "A", chain = { 101 }, objectives = {} } end
	if id == 101 then return { id = 101, title = "Follow-up", level = 13, faction = "A", chain = {}, objectives = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 100 then return { id = id, title = "Dungeon Quest", pre = { 200 }, preAny = {} } end
	if id == 101 then return { id = id, title = "Follow-up", pre = {}, preAny = {} } end
	if id == 200 then return { id = id, title = "Outdoor prerequisite", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 15, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return completed[id] or false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test-dungeon"))
local found = {}
for _, q in ipairs(result.tasks) do found[q.id] = q end
assert(found[100] and found[101] and found[200], "dungeon chain and outdoor prerequisite are included")
assert(found[200].kind == "prerequisite", "outdoor prerequisite is explicitly classified")
assert(result.complete == false, "unfinished chain and prerequisite must block completion")
found[100].title = "mutated"
assert(D.Quest("test-dungeon", 100).title == "Dungeon Quest", "API result must be detached")
emit({ complete = result.complete, count = #result.tasks, prerequisite = found[200].kind })
`,
	}).emitted;
	assert.deepEqual(out, { complete: false, count: 3, prerequisite: 'prerequisite' });
});


test('preAny alternatives are displayed but only one branch is required', () => {
	const [out] = runAddon({
		addons: ['Polestar'],
		login: true,
		script: \`
local D, C, K = Polestar.Dungeons, Polestar.Codex, Polestar.Compat
local done = { [301] = true }
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Branch Dungeon", minLevel = 10, quests = { A = 1, H = 0 } } end
D.List = function() return { { key = "branch-dungeon", name = "Branch Dungeon", minLevel = 10, quests = { A = 1, H = 0 } } } end
D.Quests = function() return { { id = 300, title = "Choose a path", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 300 then return { id = 300, title = "Choose a path", faction = "A", chain = {} } end
	return nil
end
D.QuestFor = function() return nil end
K.GetPlayerInfo = function() return { faction = "Alliance", level = 20, class = "MAGE", race = "Human" } end
K.IsQuestCompleted = function(id) return done[id] or false end
K.IsOnQuest = function() return false end
K.IsQuestReadyForTurnIn = function() return false end
Polestar.Lookup.QuestBlock = function() return nil end
Polestar.Lookup.QuestSide = function() return nil end
C.Quest = function(id)
	if id == 300 then return { id = id, title = "Choose a path", faction = "A", pre = {}, preAny = { 301, 302 } } end
	if id == 301 then return { id = id, title = "Completed route", pre = {}, preAny = {} } end
	if id == 302 then return { id = id, title = "Alternate route", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
local first = assert(Polestar.API.Dungeons.GetTasks("branch-dungeon"))
local by = {}
for _, q in ipairs(first.tasks) do by[q.id] = q end
assert(by[301] and by[302], "both viable alternatives are shown")
assert(by[301].required == true and by[301].selectedAlternative == true, "completed alternative is selected")
assert(by[302].required == false, "the other alternative does not block completion")
assert(first.complete == false, "the dungeon quest itself remains unfinished")
done[300] = true
local second = assert(Polestar.API.Dungeons.GetTasks("branch-dungeon"))
assert(second.complete == true, "one completed alternative satisfies preAny")
emit({ selected = by[301].selectedAlternative, optional = by[302].required == false, complete = second.complete })
\`,
	}).emitted;
	assert.deepEqual(out, { selected: true, optional: true, complete: true });
});

test('companion stays in the current dungeon until its quests are complete, then stops after the last dungeon', () => {
	const [out] = runAddon({
		stubs: ['stub_world.lua'],
		addons: ['Polestar', 'Polestar_DungeonRoute'],
		script: \`
local w = stub.world
w.level, w.race, w.raceName, w.faction = 20, "Human", "Human", "Alliance"
w.class, w.className = "MAGE", "MAGE"
local D, C, K = Polestar.Dungeons, Polestar.Codex, Polestar.Compat
local done = {}
local data = {
	{ key = "first", name = "First Dungeon", minLevel = 10, quests = { A = 1, H = 0 } },
	{ key = "second", name = "Second Dungeon", minLevel = 15, quests = { A = 1, H = 0 } },
}
local roots = { first = 401, second = 402 }
local page = {
	[401] = { id = 401, title = "First instance quest", faction = "A", chain = {} },
	[402] = { id = 402, title = "Second instance quest", faction = "A", chain = {} },
}
D.Load = function() return true end
D.List = function() return data end
D.Get = function(key) for _, d in ipairs(data) do if d.key == key then return d end end end
D.Quests = function(key) return { page[roots[key]] } end
D.Quest = function(_, id) return page[id] end
D.QuestFor = function() return nil end
C.Quest = function(id) return page[id] end
C.FollowUps = function() return {} end
K.GetPlayerInfo = function() return { faction = "Alliance", level = w.level, class = "MAGE", race = "Human" } end
K.IsQuestCompleted = function(id) return done[id] or false end
K.IsOnQuest = function() return false end
K.IsQuestReadyForTurnIn = function() return false end
Polestar.Lookup.QuestBlock = function() return nil end
Polestar.Lookup.QuestSide = function() return nil end
stub.login()
assert(PolestarDungeonRouteDB.activeKey == "first", "first eligible dungeon starts the route")
done[401] = true
stub.fire("QUEST_TURNED_IN", 401)
assert(PolestarDungeonRouteDB.activeKey == "second", "second dungeon starts only after first is complete")
done[402] = true
stub.fire("QUEST_TURNED_IN", 402)
assert(PolestarDungeonRouteDB.finished == true, "route ends after the last dungeon")
assert(PolestarDungeonRouteDB.activeKey == nil, "route does not continue into ordinary quests")
emit({ active = PolestarDungeonRouteDB.activeKey or false, finished = PolestarDungeonRouteDB.finished })
\`,
	}).emitted;
	assert.deepEqual(out, { active: false, finished: true });
});
