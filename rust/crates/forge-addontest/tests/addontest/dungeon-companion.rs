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
assert(found[200].objectives[1].k == "kill" and found[200].objectives[1].n == 1,
	"Codex-only prerequisite objectives use the public journal schema")
assert(found[100].startIDs.npc[1] == 123 and found[100].finishIDs.npc[1] == 456,
	"Codex-only giver and ender references are preserved as ID lists")
assert(found[100].objectives[1].k == "kill" and found[100].objectives[1].n == 2,
	"Codex objectives are normalized to the journal task schema")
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
	{ key = "already-done", name = "Already done", minLevel = 28, quests = { A = 1, H = 0 } },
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


#[test]
fn journal_chain_candidates_are_visible_but_do_not_block_completion_on_their_own() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 910, title = "Dungeon quest", faction = "A", chain = { 911 } } } end
D.Quest = function(_, id)
	if id == 910 then return { id = id, title = "Dungeon quest", faction = "A", chain = { 911 } } end
	if id == 911 then return { id = id, title = "Breadcrumb candidate", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 910 then return { id = id, title = "Dungeon quest", pre = {}, preAny = {} } end
	if id == 911 then return { id = id, title = "Breadcrumb candidate", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 40, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 910 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
local candidate
for _, task in ipairs(result.tasks) do if task.id == 911 then candidate = task end end
assert(candidate and candidate.kind == "chain_candidate" and candidate.required == false,
	"journal-chain entries without a blocking Codex relation are display-only candidates")
assert(result.complete == true, "an optional breadcrumb/candidate must not hold the route open")
emit({ complete = result.complete, candidate = candidate.kind, required = candidate.required })
"#);
	assert_eq!(out, json!({ "complete": true, "candidate": "chain_candidate", "required": false }));
}

#[test]
fn parent_quests_must_be_in_the_log_before_a_child_and_a_taken_child_survives_parent_turnin() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 920, title = "Child quest", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 920 then return { id = id, title = "Child quest", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 920 then return { id = id, title = "Child quest", faction = "A", pre = {}, preAny = {}, parent = 921 } end
	if id == 921 then return { id = id, title = "Parent quest", faction = "A", pre = {}, preAny = {}, start = { npc = { 1 } } } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 40, class = "MAGE", race = "Human" } end
local mode = "not-taken"
Polestar.Compat.IsQuestCompleted = function(id)
	return (mode == "parent-missed" and id == 921)
		or (mode == "all-done" and (id == 920 or id == 921))
		or (mode == "child-taken-parent-done" and id == 921)
end
Polestar.Compat.IsOnQuest = function(id)
	return (mode == "parent-in-log" and id == 921)
		or (mode == "child-taken-parent-done" and id == 920)
end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local blocked = assert(Polestar.API.Dungeons.GetTasks("test"))
local states = {}
for _, task in ipairs(blocked.tasks) do states[task.id] = task.status end
assert(states[920] == "blocked_parent" and states[921] == "available")
mode = "parent-in-log"
local logged = assert(Polestar.API.Dungeons.GetTasks("test"))
states = {}
for _, task in ipairs(logged.tasks) do states[task.id] = task.status end
assert(states[920] == "available" and states[921] == "active", "child unlocks while parent is in the log")
mode = "child-taken-parent-done"
local taken = assert(Polestar.API.Dungeons.GetTasks("test"))
states = {}
for _, task in ipairs(taken.tasks) do states[task.id] = task.status end
assert(states[920] == "active" and states[921] == "completed")
assert(taken.complete == false, "taken child remains tracked until its own hand-in")
mode = "parent-missed"
local missed = assert(Polestar.API.Dungeons.GetTasks("test"))
states = {}
for _, task in ipairs(missed.tasks) do states[task.id] = task.status end
assert(states[920] == "missed_parent" and missed.complete == false)
mode = "all-done"
local finished = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(finished.complete == true)
emit({ blocked = blocked.complete, logged = logged.complete, taken = taken.complete,
	missed = missed.complete, childState = states[920], finished = finished.complete })
"#);
	assert_eq!(out, json!({
		"blocked": false, "logged": false, "taken": false, "missed": false,
		"childState": "missed_parent", "finished": true
	}));
}


#[test]
fn quest_level_without_an_explicit_minimum_does_not_invent_an_acceptance_gate() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 930, title = "High-level quest", faction = "A", level = 45, chain = {} } } end
D.Quest = function(_, id)
	if id == 930 then return { id = id, title = "High-level quest", faction = "A", level = 45, chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id) return { id = id, title = "High-level quest", level = 45, pre = {}, preAny = {} } end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 20, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.tasks[1].status == "available",
	"quest difficulty level alone must not be treated as its minimum acceptance level")
emit({ status = result.tasks[1].status })
"#);
	assert_eq!(out, json!({ "status": "available" }));
}


#[test]
fn followups_are_required_only_when_their_codex_all_of_pre_names_the_dungeon_task() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 940, title = "Dungeon quest", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 940 then return { id = id, title = "Dungeon quest", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 940 then return { id = id, title = "Dungeon quest", pre = {}, preAny = {} } end
	if id == 941 then return { id = id, title = "Mandatory follow-up", pre = { 940 }, preAny = {} } end
	if id == 942 then return { id = id, title = "Alternative follow-up", pre = {}, preAny = { 940 } } end
end
C.FollowUps = function(id)
	if id == 940 then return { C.Quest(941), C.Quest(942) } end
	return {}
end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
local done = { [940] = true }
Polestar.Compat.IsQuestCompleted = function(id) return done[id] or false end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local open = assert(Polestar.API.Dungeons.GetTasks("test"))
local found = {}
for _, task in ipairs(open.tasks) do found[task.id] = task end
assert(found[941] and found[941].kind == "follow_up" and found[941].required == true)
assert(found[942] and found[942].kind == "follow_up" and found[942].required == false)
assert(open.complete == false, "mandatory follow-up remains part of the dungeon route")
done[941] = true
local finished = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(finished.complete == true, "any-only follow-up is informative and does not block")
emit({ mandatory = found[941].required, optional = found[942].required, open = open.complete, finished = finished.complete })
"#);
	assert_eq!(out, json!({ "mandatory": true, "optional": false, "open": false, "finished": true }));
}

#[test]
fn older_codex_records_without_preany_remain_usable() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 950, title = "Legacy task", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 950 then return { id = id, title = "Legacy task", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id) return { id = id, title = "Legacy task", pre = {} } end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 950 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(result.complete == true and result.tasks[1].dataResolved == true,
	"older Codex records with a pre array and no preAny are valid")
emit({ complete = result.complete, resolved = result.tasks[1].dataResolved })
"#);
	assert_eq!(out, json!({ "complete": true, "resolved": true }));
}

#[test]
fn parent_quests_are_required_in_the_log_until_the_child_is_taken() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 960, title = "Child", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 960 then return { id = id, title = "Child", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 960 then return { id = id, title = "Child", pre = {}, preAny = {}, parent = 961 } end
	if id == 961 then return { id = id, title = "Parent", pre = {}, preAny = {}, start = { npc = { 123 } } } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
local state = "parent-active"
Polestar.Compat.IsQuestCompleted = function(id) return state == "child-done" and id == 960 or state == "both-done" and (id == 960 or id == 961) or state == "parent-done" and id == 961 end
Polestar.Compat.IsOnQuest = function(id) return state == "parent-active" and id == 961 or state == "child-active" and id == 960 end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local readyParent = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(readyParent.complete == false, "the child itself is still unfinished")
state = "child-active"
local childTaken = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(childTaken.complete == false)
state = "both-done"
local completed = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(completed.complete == true, "parent hand-in is resolved once its child is complete")
state = "parent-done"
local missed = assert(Polestar.API.Dungeons.GetTasks("test"))
assert(missed.complete == false, "turning in a parent before taking the child must not look complete")
local statuses = {}
for _, task in ipairs(missed.tasks) do statuses[task.id] = task.status end
assert(statuses[960] == "missed_parent")
emit({ parentActive = readyParent.complete, childActive = childTaken.complete,
	completed = completed.complete, missed = missed.complete, childStatus = statuses[960] })
"#);
	assert_eq!(out, json!({ "parentActive": false, "childActive": false, "completed": true, "missed": false, "childStatus": "missed_parent" }));
}


#[test]
fn companion_reselects_the_route_when_the_character_faction_changes() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
local faction = "Alliance"
UnitFactionGroup = function() return faction end
UnitLevel = function() return 30 end
Polestar.API.Dungeons.List = function()
	return {
		{ key = "alliance", name = "Alliance instance", minLevel = 20, quests = { A = 1, H = 0 } },
		{ key = "horde", name = "Horde instance", minLevel = 20, quests = { A = 0, H = 1 } },
	}
end
local calls = {}
Polestar.API.Dungeons.GetTasks = function(key)
	calls[key] = (calls[key] or 0) + 1
	return { dungeon = { name = key }, faction = faction, level = 30, complete = false,
		tasks = { { id = key == "alliance" and 970 or 971, title = key, kind = "dungeon", required = true, status = "available" } },
		unresolved = {} }
end
stub.login()
assert(PolestarDungeonRouteDB.activeKey == "alliance")
assert(PolestarDungeonRouteDB.faction == "A")
faction = "Horde"
stub.fire("PLAYER_ENTERING_WORLD", true, false)
assert(PolestarDungeonRouteDB.activeKey == "horde", "route state from the old side must be discarded")
assert(PolestarDungeonRouteDB.faction == "H")
emit({ active = PolestarDungeonRouteDB.activeKey, faction = PolestarDungeonRouteDB.faction,
	allianceCalls = calls.alliance, hordeCalls = calls.horde })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "active": "horde", "faction": "H", "allianceCalls": 2, "hordeCalls": 1 }));
}


#[test]
fn companion_panel_renders_the_outdoor_prerequisite_and_task_objective() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 30 end
Polestar.API.Dungeons.List = function()
	return { { key = "test", name = "Test instance", minLevel = 20, quests = { A = 1, H = 0 } } }
end
Polestar.API.Dungeons.GetTasks = function()
	return {
		dungeon = { name = "Test instance" }, faction = "Alliance", level = 30,
		complete = false, unresolved = {},
		tasks = { {
			id = 980, title = "Outdoor pre-test", kind = "prerequisite", source = "pre",
			required = true, inside = false, status = "available",
			objectiveText = "Collect the sealed letter",
		} },
	}
end
stub.login()
SlashCmdList.POLESTARDUNGEONROUTE("")
local panel = assert(stub.frame("PolestarDungeonRoutePanel"))
assert(panel:IsShown(), "the slash command opens the companion panel")
local lines = {}
for _, fontString in ipairs(stub.strings) do
	local value = fontString:GetText()
	if value then lines[#lines + 1] = value end
end
local text = table.concat(lines, "\n")
assert(text:find("[野外前置]", 1, true), "outdoor prerequisites must be labelled explicitly")
assert(text:find("Outdoor pre-test", 1, true))
assert(text:find("Collect the sealed letter", 1, true), "the quest objective is visible")
emit({ shown = panel:IsShown(), hasOutdoorLabel = text:find("[野外前置]", 1, true) ~= nil,
	hasObjective = text:find("Collect the sealed letter", 1, true) ~= nil })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "shown": true, "hasOutdoorLabel": true, "hasObjective": true }));
}


#[test]
fn companion_moves_to_the_next_unaccepted_task_inside_the_same_dungeon() {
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
		{ key = "first", name = "First dungeon", minLevel = 20, quests = { A = 2, H = 0 } },
		{ key = "second", name = "Second dungeon", minLevel = 30, quests = { A = 1, H = 0 } },
	}
end
local phase = 1
local calls = {}
Polestar.API.Dungeons.GetTasks = function(key)
	calls[key] = (calls[key] or 0) + 1
	if key == "second" then
		return { dungeon = { key = key, name = "Second dungeon" }, complete = false, tasks = {
			{ id = 204, title = "Other dungeon quest", required = true, status = "available", dataResolved = true },
		} }
	end
	local tasks
	if phase == 1 then
		tasks = {
			{ id = 201, title = "Already accepted", required = true, status = "active", dataResolved = true },
			{ id = 202, title = "Next quest", required = true, status = "available", dataResolved = true,
				inside = false, start = { map = 1, x = 0.25, y = 0.35, name = "Quest giver" } },
			{ id = 203, title = "Still blocked", required = true, status = "blocked_prerequisite", dataResolved = true },
		}
	else
		tasks = {
			{ id = 201, title = "Already accepted", required = true, status = "active", dataResolved = true },
			{ id = 202, title = "Now accepted", required = true, status = "active", dataResolved = true },
			{ id = 203, title = "Next series step", required = true, status = "available", dataResolved = true,
				inside = true },
		}
	end
	return { dungeon = { key = key, name = "First dungeon" }, faction = "Alliance", level = 35,
		complete = false, tasks = tasks, unresolved = {} }
end
local nav = {}
Polestar.Dungeons = {
	GuideToPoint = function(point, label) nav[#nav + 1] = { kind = "giver", label = label }; return true end,
	GuideTo = function(key) nav[#nav + 1] = { kind = "entrance", key = key }; return true end,
}
stub.login()
assert(PolestarDungeonRouteDB.activeKey == "first", "the route must stay in the selected dungeon")
assert(#nav == 1 and nav[1].kind == "giver" and nav[1].label == "Next quest",
	"accepting one quest should navigate to the next available quest, not another dungeon")
phase = 2
stub.fire("QUEST_ACCEPTED")
assert(PolestarDungeonRouteDB.activeKey == "first", "an unfinished dungeon must remain selected")
assert(#nav == 2 and nav[2].kind == "entrance" and nav[2].key == "first",
	"an unlocked inside-dungeon follow-up should navigate to this dungeon's entrance")
assert(calls.second == nil, "do not load the next dungeon while required tasks remain")
emit({ active = PolestarDungeonRouteDB.activeKey, navCount = #nav,
	firstTarget = nav[1].label, secondTarget = nav[2].kind, secondDungeonCalls = calls.second or 0 })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "active": "first", "navCount": 2,
		"firstTarget": "Next quest", "secondTarget": "entrance", "secondDungeonCalls": 0 }));
}


#[test]
fn companion_moves_to_the_dungeon_entry_when_the_active_chain_unlocks_an_inside_step() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 40 end
Polestar.API.Dungeons.List = function()
	return { { key = "test", name = "Test dungeon", minLevel = 20, quests = { A = 2, H = 0 } } }
end
local phase = 1
local nav = {}
Polestar.API.Dungeons.GetTasks = function(key)
	local tasks
	if phase == 1 then
		tasks = {
			{ id = 1001, title = "Outdoor chain step", required = true, dataResolved = true,
				status = "active", inside = false, followUps = { 1002 } },
			{ id = 1002, title = "Dungeon chain step", required = true, dataResolved = true,
				status = "blocked_prerequisite", inside = true },
			{ id = 1003, title = "Unrelated available quest", required = true, dataResolved = true,
				status = "available", inside = false, start = { map = 1, x = 0.2, y = 0.3 } },
		}
	else
		tasks = {
			{ id = 1001, title = "Outdoor chain step", required = true, dataResolved = true,
				status = "active", inside = false, followUps = { 1002 } },
			{ id = 1002, title = "Dungeon chain step", required = true, dataResolved = true,
				status = "available", inside = true },
			{ id = 1003, title = "Unrelated available quest", required = true, dataResolved = true,
				status = "available", inside = false, start = { map = 1, x = 0.2, y = 0.3 } },
		}
	end
	return { dungeon = { key = key, name = "Test dungeon" }, faction = "Alliance",
		level = 40, complete = false, unresolved = {}, tasks = tasks }
end
Polestar.Dungeons = {
	GuideTo = function(key) nav[#nav + 1] = { kind = "entrance", key = key }; return true end,
	GuideToPoint = function(point, label) nav[#nav + 1] = { kind = "giver", label = label }; return true end,
}
stub.login()
assert(#nav == 1 and nav[1].kind == "giver" and nav[1].label == "Outdoor chain step",
	"while the linked dungeon step is still blocked, stay on the active chain task")
phase = 2
stub.fire("QUEST_LOG_UPDATE")
assert(#nav == 2 and nav[2].kind == "entrance" and nav[2].key == "test",
	"once the active chain unlocks its inside step, navigate to the dungeon entrance")
emit({ navCount = #nav, first = nav[1].label, second = nav[2].kind })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "navCount": 2, "first": "Outdoor chain step", "second": "entrance" }));
}


#[test]
fn companion_follows_an_already_accepted_required_child_before_unrelated_available_tasks() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 40 end
Polestar.API.Dungeons.List = function()
	return { { key = "test", name = "Test dungeon", minLevel = 20, quests = { A = 1, H = 0 } } }
end
local nav = {}
Polestar.API.Dungeons.GetTasks = function(key)
	return { dungeon = { key = key, name = "Test dungeon" }, faction = "Alliance",
		level = 40, complete = false, unresolved = {}, tasks = {
			{ id = 1101, title = "Previous chain step", required = true, dataResolved = true,
				status = "completed", followUps = { 1102 } },
			{ id = 1102, title = "Accepted dungeon step", required = true, dataResolved = true,
				status = "active", inside = true, followUps = {} },
			{ id = 1103, title = "Unrelated available task", required = true, dataResolved = true,
				status = "available", inside = false, start = { map = 1, x = 0.2, y = 0.3 } },
		} }
end
Polestar.Dungeons = {
	GuideTo = function(key) nav[#nav + 1] = { kind = "entrance", key = key }; return true end,
	GuideToPoint = function(point, label) nav[#nav + 1] = { kind = "giver", label = label }; return true end,
}
stub.login()
assert(#nav == 1 and nav[1].kind == "entrance" and nav[1].key == "test",
	"an already accepted required child is the current chain step and outranks unrelated available tasks")
emit({ navCount = #nav, target = nav[1].kind })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "navCount": 1, "target": "entrance" }));
}

#[test]
fn companion_allows_an_independent_same_dungeon_task_when_active_task_has_no_required_successor() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 40 end
Polestar.API.Dungeons.List = function()
	return { { key = "test", name = "Test dungeon", minLevel = 20, quests = { A = 2, H = 0 } } }
end
local nav = {}
Polestar.API.Dungeons.GetTasks = function(key)
	return { dungeon = { key = key, name = "Test dungeon" }, faction = "Alliance",
		level = 40, complete = false, unresolved = {}, tasks = {
			{ id = 1201, title = "Accepted independent task", required = true, dataResolved = true,
				status = "active", inside = false, followUps = {} },
			{ id = 1202, title = "Next independent task", required = true, dataResolved = true,
				status = "available", inside = false, start = { map = 1, x = 0.2, y = 0.3 } },
		} }
end
Polestar.Dungeons = {
	GuideTo = function(key) nav[#nav + 1] = { kind = "entrance", key = key }; return true end,
	GuideToPoint = function(point, label) nav[#nav + 1] = { kind = "giver", label = label }; return true end,
}
stub.login()
assert(#nav == 1 and nav[1].kind == "giver" and nav[1].label == "Next independent task",
	"an independent task in the same dungeon can follow when the active task has no mandatory successor")
emit({ navCount = #nav, target = nav[1].label })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "navCount": 1, "target": "Next independent task" }));
}


#[test]
fn companion_guides_a_ready_quest_to_its_finish_location_not_its_pickup_location() {
	let out = emitted(&RunAddon {
		stubs: vec!["stub_world.lua"],
		addons: vec![
			Addon::files("Polestar", &FILES),
			Addon::files("Polestar_DungeonRoute", &["Polestar_DungeonRoute.lua"]),
		],
		script: r#"
UnitFactionGroup = function() return "Alliance" end
UnitLevel = function() return 40 end
Polestar.API.Dungeons.List = function()
	return { { key = "test", name = "Test dungeon", minLevel = 20, quests = { A = 1, H = 0 } } }
end
local nav = {}
Polestar.API.Dungeons.GetTasks = function(key)
	return { dungeon = { key = key, name = "Test dungeon" }, faction = "Alliance",
		level = 40, complete = false, unresolved = {}, tasks = {
			{ id = 1301, title = "Ready to hand in", required = true, dataResolved = true,
				status = "ready", inside = true,
				start = { map = 1, x = 0.1, y = 0.2, name = "Original giver" },
				finish = { map = 2, x = 0.7, y = 0.8, name = "Hand-in NPC", inside = false } },
		} }
end
Polestar.Dungeons = {
	GuideTo = function(key) nav[#nav + 1] = { kind = "entrance", key = key }; return true end,
	GuideToPoint = function(point, label) nav[#nav + 1] = { kind = "point", name = point.name, label = label, map = point.map }; return true end,
}
stub.login()
assert(#nav == 1 and nav[1].kind == "point" and nav[1].name == "Hand-in NPC" and nav[1].map == 2,
	"a ready quest should guide to the hand-in NPC, not the original giver or dungeon entrance")
emit({ target = nav[1].name, map = nav[1].map })
"#.into(),
		..Default::default()
	})
	.remove(0);
	assert_eq!(out, json!({ "target": "Hand-in NPC", "map": 2 }));
}
