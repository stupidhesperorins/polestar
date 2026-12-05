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
