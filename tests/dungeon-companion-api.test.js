'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

function runFixture(lua) {
	const [result] = runAddon({
		addons: ['Polestar'],
		login: true,
		script: lua,
	});
	return result;
}

test('public dungeon API includes chains and outdoor prerequisites, without exposing mutable internals', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return { { key = "test-dungeon", name = "Test Dungeon", quests = { A = 1, H = 0 } } } end
D.Get = function(key) return key == "test-dungeon" and { key = key, name = "Test Dungeon", minLevel = 10 } end
D.Quests = function() return { { id = 100, title = "Dungeon Quest", level = 12, minLevel = 10, faction = "A", chain = { 101 } } } end
D.Quest = function(_, id)
	if id == 100 then return { id = id, title = "Dungeon Quest", level = 12, faction = "A", chain = { 101 }, objectives = {} } end
	if id == 101 then return { id = id, title = "Follow-up", level = 13, faction = "A", chain = {}, objectives = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 100 then return { id = id, title = "Dungeon Quest", pre = { 200 }, preAny = {} } end
	if id == 101 then return { id = id, title = "Follow-up", pre = {}, preAny = {} } end
	if id == 200 then return { id = id, title = "Outdoor prerequisite", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 15, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 100 end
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
emit({ count = #result.tasks, complete = result.complete, prerequisite = found[200].kind })
`);
	assert.deepEqual(out, { count: 3, complete: false, prerequisite: 'prerequisite' });
});

test('preAny quest prerequisites are alternatives, not an AND list', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return {} end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 300, title = "Branch Quest", faction = "A", chain = {} } } end
D.Quest = function(_, id) if id == 300 then return { id = id, title = "Branch Quest", faction = "A", chain = {} } end end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 300 then return { id = id, title = "Branch Quest", pre = {}, preAny = { 301, 302 } } end
	if id == 301 then return { id = id, title = "Choice A", pre = {}, preAny = {} } end
	if id == 302 then return { id = id, title = "Choice B", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 30, class = "MAGE", race = "Human" } end
local done = { [300] = true, [301] = true }
Polestar.Compat.IsQuestCompleted = function(id) return done[id] or false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local once = assert(Polestar.API.Dungeons.GetTasks("test"))
local optional = {}
for _, q in ipairs(once.tasks) do if q.id == 301 or q.id == 302 then optional[#optional + 1] = q end end
assert(#optional == 2 and optional[1].required == false and optional[2].required == false,
	"preAny alternatives should be listed as optional choices")
assert(once.complete == true, "one completed alternative satisfies the any-prerequisite group")
done[301] = false
local twice = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(twice.complete == false, "no completed alternative keeps the dungeon task blocked")
local root
for _, q in ipairs(twice.tasks) do if q.id == 300 then root = q end end
assert(root.status == "blocked_prerequisite")
emit({ once = once.complete, twice = twice.complete, optionalCount = #optional })
`);
	assert.deepEqual(out, { once: true, twice: false, optionalCount: 2 });
});

test('a missing Codex quest record keeps a dungeon task unresolved', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return {} end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 400, title = "Undocumented Quest", faction = "A", chain = {} } } end
D.Quest = function(_, id) if id == 400 then return { id = id, title = "Undocumented Quest", faction = "A", chain = {} } end end
D.QuestFor = function() return nil end
C.Quest = function() return { id = 400, title = "Undocumented Quest" } end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 30, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return true end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.complete == false, "a title-only Codex placeholder cannot establish full completion")
assert(result.tasks[1].status == "unresolved")
emit({ complete = result.complete, status = result.tasks[1].status })
`);
	assert.deepEqual(out, { complete: false, status: 'unresolved' });
});


test('a mutually exclusive dungeon quest is resolved when its closing alternative is taken', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return {} end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 500, title = "Exclusive Branch A", faction = "A", chain = {}, closedBy = { 501 } } } end
D.Quest = function(_, id)
	if id == 500 then return { id = id, title = "Exclusive Branch A", faction = "A", chain = {}, closedBy = { 501 } } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 500 then return { id = id, title = "Exclusive Branch A", pre = {}, preAny = {}, closedBy = { 501 } } end
	if id == 501 then return { id = id, title = "Exclusive Branch B", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 30, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 501 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.tasks[1].status == "superseded")
assert(result.complete == true, "a mutually exclusive task closed by its alternative is resolved")
emit({ complete = result.complete, status = result.tasks[1].status })
`);
	assert.deepEqual(out, { complete: true, status: 'superseded' });
});


test('journal class-only dungeon quests are excluded for other classes', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return {} end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 700, title = "Warrior-only Quest", faction = "A", classes = { "WARRIOR" }, chain = {} } } end
D.Quest = function(_, id)
	if id == 700 then return { id = id, title = "Warrior-only Quest", faction = "A", classes = { "WARRIOR" }, chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id) return { id = id, title = "Warrior-only Quest", pre = {}, preAny = {} } end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 30, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(#result.tasks == 0, "a different class's exclusive quest should not enter the route")
assert(result.complete == true)
emit({ taskCount = #result.tasks, complete = result.complete })
`);
	assert.deepEqual(out, { taskCount: 0, complete: true });
});


test('accepted dungeon quests remain tracked after the character level changes', () => {
	const out = runFixture(`
local D, C = Polestar.Dungeons, Polestar.Codex
D.Load = function() return true end
D.List = function() return {} end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 800, title = "Accepted Quest", faction = "A", level = 40, minLevel = 35, chain = {} } } end
D.Quest = function(_, id)
	if id == 800 then return { id = id, title = "Accepted Quest", faction = "A", level = 40, minLevel = 35, chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id) return { id = id, title = "Accepted Quest", level = 40, minLevel = 35, pre = {}, preAny = {} } end
C.FollowUps = function() return {} end
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 20, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return false end
Polestar.Compat.IsOnQuest = function(id) return id == 800 end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.tasks[1].status == "active", "accepted quest remains active regardless of current level")
assert(result.complete == false)
emit({ status = result.tasks[1].status, complete = result.complete })
`);
	assert.deepEqual(out, { status: 'active', complete: false });
});
