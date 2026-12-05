'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { runAddon } = require('./helpers/lua');

function runDual(noDungeon = false, wrongClass = false) {
  const flag = noDungeon ? 'true' : 'false';
  const script = `
local C = Polestar.Compat
C.GetPlayerInfo = function() return { level = 30, class = "MAGE", race = "Human", faction = "Alliance" } end
C.IsQuestCompleted = function(id) return id == 101 end
C.IsOnQuest = function(id) return id == 102 end
local G = Polestar.Guides
G.Matches = function() return true end
G.GuideMatches = function(g) return not WRONG_CLASS or g.id ~= "test-mage-chain" end
G.Get = function(id)
 if id ~= "test-mage-chain" then return nil end
 return { id = id, title = "Mage class chain", steps = {
  { goals = {
   { t = "accept", quest = 101, title = "Done quest" },
   { t = "accept", quest = 102, title = "Active quest" },
   { t = "accept", quest = 103, title = "Next quest" },
  } },
 } }
end
G.List = function() return {} end
local E = Polestar.Engine
E.GetTabs = function() return { { category = "Class", guideId = "test-mage-chain" } } end
E.GetGuideState = function() return "started" end
E.OpenTab = function(id, activate) return id == "test-mage-chain" and 1 or nil end
local D = Polestar.Dungeons
D.IsEnabled = function() return true end
D.PickUp = function(key) return key == "test-dungeon" and "lookup/dungeon/test-dungeon" or nil end
D.BestAt = function() return 28 end
D.OfferLevel = function(q) return q.level or 28 end
D.List = function()
 if NO_DUNGEON then return {} end
 return {
  { key = "test-dungeon", kind = "dungeon", name = "Test Dungeon",
   floor = 35, minLevel = 28, maxLevel = 36, quests = { A = 1, H = 0 },
   entrance = { map = 1, x = 10, y = 10 } },
 }
end
local onlyAvailableArg
D.PickupPlan = function(key, onlyAvailable)
 onlyAvailableArg = onlyAvailable
 if NO_DUNGEON then return nil, "nothing" end
 return { take = { { quest = { id = 201, title = "Dungeon quest" }, giver = { map = 1, x = 5, y = 5 } } },
  carried = {}, waiting = {} }
end
Polestar.TravelCost = function() return 60 end
local model = D.DualMainline.Model()
local opened, tracks = D.DualMainline.Open()
emit({ classStatus = model.class.status, classCount = model.class.remaining,
 classFirst = model.class.tasks[1] and model.class.tasks[1].quest,
 dungeonStatus = model.dungeon.status, dungeonCount = model.dungeon.remaining,
 pickupOnlyAvailable = onlyAvailableArg,
 opened = opened, classOpened = tracks and tracks.class, dungeonOpened = tracks and tracks.dungeon })
`.replace(/NO_DUNGEON/g, flag).replace(/WRONG_CLASS/g, wrongClass ? "true" : "false");
  const [out] = runAddon({ stubs: ['stub_world.lua'], addons: ['Polestar'], login: true, script }).emitted;
  return out;
}

test('class and dungeon tracks are evaluated together; completed class quests disappear', () => {
  const out = runDual(false);
  assert.equal(out.classStatus, 'active');
  assert.equal(out.classCount, 2);
  assert.equal(out.classFirst, 102);
  assert.equal(out.dungeonStatus, 'ready');
  assert.equal(out.dungeonCount, 1);
  assert.equal(out.pickupOnlyAvailable, true);
  assert.equal(out.opened, true);
  assert.equal(out.classOpened, true);
  assert.equal(out.dungeonOpened, true);
});

test('an unavailable dungeon does not block the class quest track', () => {
  const out = runDual(true);
  assert.equal(out.classStatus, 'active');
  assert.equal(out.classCount, 2);
  assert.equal(out.dungeonStatus, 'unavailable');
  assert.equal(out.dungeonCount, 0);
});


test("an active class tab for another class is not used as this character's class track", () => {
  const out = runDual(false, true);
  assert.equal(out.classStatus, 'unavailable');
  assert.equal(out.classCount, 0);
  assert.equal(out.dungeonStatus, 'ready');
});
