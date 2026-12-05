//! Conservative handling of mutually exclusive quests inside any-of prerequisites.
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
fn an_unlisted_closing_quest_does_not_satisfy_a_preany_group_by_superseding_one_member() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 600, title = "Gate", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 600 then return { id = id, title = "Gate", faction = "A", chain = {} } end
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 600 then return { id = id, title = "Gate", pre = {}, preAny = { 601, 602 } } end
	if id == 601 then return { id = id, title = "Superseded option", pre = {}, preAny = {}, closedBy = { 603 } } end
	if id == 602 then return { id = id, title = "Other option", pre = {}, preAny = {} } end
	if id == 603 then return { id = id, title = "Closing quest", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 600 or id == 603 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
local states = {}
for _, task in ipairs(result.tasks) do states[task.id] = task.status end
assert(states[601] == "superseded")
assert(result.complete == false, "a closing quest outside the any-of group cannot satisfy that group")
emit({ complete = result.complete, option = states[601] })
"#);
	assert_eq!(out, json!({ "complete": false, "option": "superseded" }));
}


#[test]
fn excluded_required_prerequisites_and_empty_any_groups_block_completion_without_showing_class_quests() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 2, H = 0 } } end
D.Quests = function()
	return {
		{ id = 610, title = "Mandatory gate", faction = "A", chain = {} },
		{ id = 620, title = "Any gate", faction = "A", chain = {} },
	}
end
D.Quest = function(_, id)
	if id == 610 then return { id = id, title = "Mandatory gate", faction = "A", chain = {} } end
	if id == 620 then return { id = id, title = "Any gate", faction = "A", chain = {} } end
	if id == 611 then return { id = id, title = "Class-only pre", faction = "A", classes = { "WARRIOR" }, chain = {} } end
	if id == 621 then return { id = id, title = "Class-only option", faction = "A", classes = { "WARRIOR" }, chain = {} } end
end
D.QuestFor = function(q)
	if q.id == 611 or q.id == 621 then return { classes = { "WARRIOR" } }, "class" end
	return nil
end
C.Quest = function(id)
	if id == 610 then return { id = id, title = "Mandatory gate", pre = { 611 }, preAny = {} } end
	if id == 620 then return { id = id, title = "Any gate", pre = {}, preAny = { 621 } } end
	if id == 611 then return { id = id, title = "Class-only pre", pre = {}, preAny = {} } end
	if id == 621 then return { id = id, title = "Class-only option", pre = {}, preAny = {} } end
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function() return true end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
local ids, unresolved = {}, {}
for _, task in ipairs(result.tasks) do ids[task.id] = true end
for _, id in ipairs(result.unresolved) do unresolved[id] = true end
assert(not ids[611] and not ids[621], "class-only quest rows must not be shown")
assert(unresolved["excluded-prerequisite:611"], "an excluded mandatory prerequisite must fail closed")
assert(unresolved["no-eligible-preAny-alternative:620"], "an any group with no eligible alternative must fail closed")
assert(result.complete == false)
emit({ count = #result.tasks, complete = result.complete,
	mandatory = unresolved["excluded-prerequisite:611"],
	any = unresolved["no-eligible-preAny-alternative:620"] })
"#);
	assert_eq!(out, json!({ "count": 2, "complete": false, "mandatory": true, "any": true }));
}


#[test]
fn missing_mandatory_prerequisites_remain_visible_as_unresolved_rows() {
	let out = run(r#"
local D, C = {}, {}
D.Load = function() return true end
D.Get = function(key) return { key = key, name = "Test", quests = { A = 1, H = 0 } } end
D.Quests = function() return { { id = 630, title = "Dungeon task", faction = "A", chain = {} } } end
D.Quest = function(_, id)
	if id == 630 then return { id = id, title = "Dungeon task", faction = "A", chain = {} } end
	return nil
end
D.QuestFor = function() return nil end
C.Quest = function(id)
	if id == 630 then return { id = id, title = "Dungeon task", pre = { 631 }, preAny = {} } end
	return nil
end
C.FollowUps = function() return {} end
Polestar.Dungeons, Polestar.Codex = D, C
Polestar.Compat.GetPlayerInfo = function() return { faction = "Alliance", level = 50, class = "MAGE", race = "Human" } end
Polestar.Compat.IsQuestCompleted = function(id) return id == 630 end
Polestar.Compat.IsOnQuest = function() return false end
Polestar.Compat.IsQuestReadyForTurnIn = function() return false end
local result = assert(Polestar.API.Dungeons.GetTasks("test"))
local found
for _, task in ipairs(result.tasks) do if task.id == 631 then found = task end end
assert(found and found.status == "unresolved" and found.required == true,
	"an unavailable mandatory prerequisite should be visible, not just an opaque warning")
assert(result.complete == false)
emit({ count = #result.tasks, complete = result.complete, missingTitle = found.title, unresolvedCount = #result.unresolved })
"#);
	assert_eq!(out, json!({ "count": 2, "complete": false, "missingTitle": "Quest 631", "unresolvedCount": 1 }));
}
