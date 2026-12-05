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
