'use strict';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

test('dungeon-only task mode is loaded by the built-in guide hub', () => {
	const xml = read('addon/Polestar/UI/UI.xml');
	const lua = read('addon/Polestar/UI/DungeonTasks.lua');
	assert.match(xml, /<Script file="DungeonTasks\.lua"\/>/);
	assert.match(lua, /key = "DungeonTasks", label = L\["仅做副本任务"\]/);
	assert.match(lua, /UI\.RegisterSection/);
	assert.match(lua, /Dg\.List\(\)/);
	assert.match(lua, /Dg\.Quests\(key, faction\(\)\)/);
});

test('dungeon-only task mode follows page quest chains recursively and uses faction codes', () => {
	const lua = read('addon/Polestar/UI/DungeonTasks.lua');
	assert.match(lua, /f == "Alliance" or f == "A" then return "A" end/);
	assert.match(lua, /f == "Horde" or f == "H" then return "H" end/);
	assert.match(lua, /for _, id in ipairs\(q\.chain or \{\}\) do add\(Dg\.Quest\(key, id\)\) end/);
	assert.match(lua, /C\.IsQuestCompleted\(id\)/);
	assert.match(lua, /C\.IsOnQuest\(id\)/);
	assert.match(lua, /C\.IsQuestReadyForTurnIn\(id\)/);
});

test('dungeon-only task mode refreshes when quest or level state changes', () => {
	const lua = read('addon/Polestar/UI/DungeonTasks.lua');
	assert.match(lua, /"QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP"/);
});
