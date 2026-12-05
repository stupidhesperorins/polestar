//! Dungeon-only companion: task graph completeness and route locking.
use forge_addontest::{emitted, Addon, RunAddon};
use serde_json::{json, Value};

const FILES: [&str; 3] = ["Core/Core.xml", "Lookup/Lookup.xml", "Dungeons/Dungeons.xml"];

fn run(script: &str) -> Value {
	emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![Addon::files("Polestar", &FILES)],
		script: script.into(),
		..Default::default()
	})
	.remove(0)
}

#[test]
fn public_api_includes_dungeon_chain_and_mandatory_outdoor_prerequisites() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return key == "test" and { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 100, title = "Dungeon quest", faction = "A", chain = { 101 } } } end
D.Quest = function(_, id)
	if id == 100 then return { id = id, title = "Dungeon quest", faction = "A", chain = { 101 }, objectives = {} } end
	if id == 101 then return { id = id, title = "Follow-up", faction = "A", chain = {}, objectives = {} } end
end
D.QuestFor = function() return nil end
D.ObjectiveText = function(q)
	if q.id == 100 then return "Defeat the dungeon boss" end
	return q.objectives and q.objectives[1] and q.objectives[1].name
end
C.Quest = function(id)
	if id == 100 then return {
		id = id, title = "Dungeon quest", pre = { 200, 101 }, preAny = {},
		start = { npc = { 123 } }, ["end"] = { npc = { 456 } },
		objectives = { { type = "kill", id = 789, count = 2, text = "Defeat the dungeon boss" } },
	} end
	if id == 101 then return { id = id, title = "Follow-up", pre = {}, preAny = {} } end
	if id == 200 then return {
		id = id, title = "Outdoor prerequisite", pre = {}, preAny = {},
		objectives = { { type = "kill", id = 999, count = 1, text = "Destroy the ward" } },
	} end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 45, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 100 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
local found = {}
for _, task in ipairs(result.tasks) do found[task.id] = task end
assert(found[100] and found[101] and found[200], "journal, chain and outdoor prerequisite must all be tracked")
assert(found[200].kind == "prerequisite" and found[200].required == true)
assert(found[101].kind == "prerequisite" and found[101].required == true)
assert(found[100].objectiveText == "Defeat the dungeon boss")
assert(found[200].objectiveText == "Destroy the ward", "Codex-only prerequisites receive objective text")
assert(found[100].start.npc[1] == 123 and found[100].finish.npc[1] == 456,
	"Codex giver and ender locations fill missing journal locations")
assert(found[100].objectives[1].type == "kill", "Codex objectives fill an empty journal objective list")
assert(result.complete == false, "one completed task cannot finish the dungeon")
found[100].title = "caller mutation"
assert(D.Quest("test", 100).title == "Dungeon quest", "public snapshot must be detached")
emit({ count = #result.tasks, complete = result.complete, prerequisite = found[200].kind })
"#);
	assert_eq!(out, json!({ "count": 3, "complete": false, "prerequisite": "prerequisite" }));
}

#[test]
fn any_prerequisites_are_or_groups_and_closed_exclusive_quests_are_superseded() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return {
	{ id = 300, title = "Branch", faction = "A", chain = {} },
	{ id = 500, title = "Exclusive choice A", faction = "A", chain = {}, closedBy = { 501 } },
} end
D.Quest = function(_, id)
	if id == 300 then return { id = id, title = "Branch", faction = "A", chain = {} } end
	if id == 500 then return { id = id, title = "Exclusive choice A", faction = "A", chain = {}, closedBy = { 501 } } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 300 then return { id = id, title = "Branch", pre = {}, preAny = { 301, 302 } } end
	if id == 301 then return { id = id, title = "Choice 1", pre = {}, preAny = {} } end
	if id == 302 then return { id = id, title = "Choice 2", pre = {}, preAny = {} } end
	if id == 500 then return { id = id, title = "Exclusive choice A", pre = {}, preAny = {}, closedBy = { 501 } } end
	if id == 501 then return { id = id, title = "Exclusive choice B", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
local done = { [300] = true, [301] = true, [500] = false, [501] = true }
Polestar.Compat.IsQuestCompleted = function(id) return done[id] or false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local first = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(first.complete == true, "one completed preAny alternative is sufficient")
local optional = 0
for _, task in ipairs(first.tasks) do
	if task.id == 301 or task.id == 302 then
		assert(task.required == false and task.kind == "prerequisite_option")
		optional = optional + 1
	end
	if task.id == 500 then assert(task.status == "superseded") end
end
assert(optional == 2, "show both choices without requiring both")
done[301] = false
local second = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(second.complete == false, "no completed any-of alternative keeps route open")
emit({ first = first.complete, second = second.complete, optional = optional })
"#);
	assert_eq!(out, json!({ "first": true, "second": false, "optional": 2 }));
}

#[test]
fn missing_records_block_completion_and_class_specific_journal_quests_are_excluded() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return {
	{ id = 400, title = "Unknown quest", faction = "A", chain = { 401 } },
	{ id = 700, title = "Warrior-only", faction = "A", classes = { "WARRIOR" }, chain = {} },
} end
D.Quest = function(_, id)
	if id == 400 then return { id = id, title = "Unknown quest", faction = "A", chain = { 401 } } end
	if id == 401 then return { id = id, title = "Chain child", faction = "A", chain = {} } end
	if id == 700 then return { id = id, title = "Warrior-only", faction = "A", classes = { "WARRIOR" }, chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 400 then return { id = id, title = "Unknown quest" } end
	if id == 401 then return { id = id, title = "Chain child", pre = {}, preAny = {} } end
	if id == 700 then return { id = id, title = "Warrior-only", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 60, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return true end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.complete == false, "a name-only placeholder is never completion evidence")
assert(#result.tasks == 2 and result.tasks[1].id == 400 and result.tasks[2].id == 401,
	"known page-chain quests remain visible even when the parent Codex record is missing")
assert(result.tasks[1].status == "unresolved")
emit({ complete = result.complete, count = #result.tasks, status = result.tasks[1].status })
"#);
	assert_eq!(out, json!({ "complete": false, "count": 2, "status": "unresolved" }));
}

#[test]
fn companion_holds_each_dungeon_until_complete_skips_other_faction_and_stops_at_the_end() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
local playerLevel = 25
UnitLevel = function() return playerLevel end
local summaries = {
	{ key = "first", name = "First", minLevel = 20, quests = { A = 1, H = 0 } },
	{ key = "already-done", name = "Already done", minLevel = 25, quests = { A = 1, H = 0 } },
	{ key = "second", name = "Second", minLevel = 30, quests = { A = 1, H = 0 } },
	{ key = "horde-only", name = "Horde only", minLevel = 20, quests = { A = 0, H = 1 } },
}
local first = { dungeon = { name = "First" }, faction = "Alliance", level = 35, complete = false,
	tasks = {
		{ id = 901, title = "First task", kind = "dungeon", required = true, status = "completed" },
		{ id = 902, title = "Follow-up still open", kind = "follow_up", required = true, status = "available" },
	}, unresolved = {} }
local alreadyDone = { dungeon = { name = "Already done" }, faction = "Alliance", level = 35, complete = true,
	tasks = { { id = 904, title = "Previously finished task", kind = "dungeon", required = true, status = "completed" } }, unresolved = {} }
local second = { dungeon = { name = "Second" }, faction = "Alliance", level = 35, complete = false,
	tasks = { { id = 903, title = "Second task", kind = "dungeon", required = true, status = "available" } }, unresolved = {} }
Polestar.API.Dungeons.List = function() return summaries end
local calls = {}
Polestar.API.Dungeons.GetTasks = function(key)
	calls[key] = (calls[key] or 0) + 1
	if key == "first" then return first end
	if key == "already-done" then return alreadyDone end
	if key == "second" then return second end
	return nil, "unknown"
end
stub.login()
assert(PolestarDungeonRouteDB.activeKey == "first", "start at first Alliance dungeon")
assert(calls.second == nil and calls["horde-only"] == nil, "do not skip incomplete work or enter the other faction")
playerLevel = 35
stub.fire("PLAYER_LEVEL_UP")
assert(PolestarDungeonRouteDB.activeKey == "first", "level-up must not move the route away from an unfinished dungeon")
first.complete = true
stub.fire("QUEST_TURNED_IN")
assert(PolestarDungeonRouteDB.activeKey == "second", "advance through already-completed next dungeons to the next unfinished one")
assert(calls["already-done"] == 1, "check a previously completed dungeon before leaving it out of the route")
second.complete = true
stub.fire("QUEST_TURNED_IN")
assert(PolestarDungeonRouteDB.finished == true and PolestarDungeonRouteDB.activeKey == nil,
	"finish after final applicable dungeon")
local count = calls.second
stub.fire("QUEST_LOG_UPDATE")
assert(calls.second == count, "terminal route must stay stopped")
emit({ active = PolestarDungeonRouteDB.activeKey or "none", finished = PolestarDungeonRouteDB.finished,
	firstCalls = calls.first, alreadyDoneCalls = calls["already-done"], secondCalls = calls.second })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "active": "none", "finished": true, "firstCalls": 4, "alreadyDoneCalls": 1, "secondCalls": 2 }));
}


#[test]
fn companion_starts_at_the_highest_dungeon_level_reached_by_the_character() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 35 end
Polestar.API.Dungeons.List = function()
	return {
		{ key = "low", name = "Low dungeon", minLevel = 20, quests = { A = 1, H = 0 } },
		{ key = "level-appropriate", name = "Level-appropriate dungeon", minLevel = 30, quests = { A = 1, H = 0 } },
	}
end
local calls = {}
Polestar.API.Dungeons.GetTasks = function(key)
	calls[key] = (calls[key] or 0) + 1
	return { dungeon = { name = key }, faction = "Alliance", level = 35, complete = false,
		tasks = {}, unresolved = {} }
end
stub.login()
assert(PolestarDungeonRouteDB.activeKey == "level-appropriate",
	"a high-level character should not be sent back to the lowest dungeon")
emit({ active = PolestarDungeonRouteDB.activeKey, lowCalls = calls.low or 0, selectedCalls = calls["level-appropriate"] })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "active": "level-appropriate", "lowCalls": 0, "selectedCalls": 2 }));
}


#[test]
fn an_accepted_quest_stays_active_below_its_level_gate_and_after_level_up() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 800, title = "Accepted dungeon quest", faction = "A", level = 40, minLevel = 35, chain = {} } } end
D.Quest = function(_, id)
	if id == 800 then return { id = id, title = "Accepted dungeon quest", faction = "A", level = 40, minLevel = 35, chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id) return { id = id, title = "Accepted dungeon quest", level = 40, minLevel = 35, pre = {}, preAny = {} } end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
local level = 20
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = level, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return false end
Polestar.Compat.IsOnQuest = function(id) return id == 800 end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local low = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(low.tasks[1].status == "active", "an accepted quest is not downgraded to waiting-level")
level = 50
local high = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(high.tasks[1].status == "active", "the accepted quest remains tracked after level-up")
assert(high.complete == false)
emit({ low = low.tasks[1].status, high = high.tasks[1].status, complete = high.complete })
"#);
	assert_eq!(out, json!({ "low": "active", "high": "active", "complete": false }));
}
