# Polestar Dungeon Route

A separate companion addon for dungeon-associated quests. It requires Polestar
and uses only the documented `Polestar.API` surface.

## Install

1. Install/update Polestar first.
2. Copy the `Polestar_DungeonRoute` folder into
   `World of Warcraft/_retail_/Interface/AddOns/`.
3. Enable **Polestar Dungeon Route** in the AddOns list.
4. Log in and type `/pdr` to print the current dungeon's task list.
5. Type `/pdr refresh` to refresh manually, or `/pdr reset` to restart
   the route selection for this character.

The companion stores its selection in its own per-character saved variables.
It does not modify Polestar's guide window or saved variables.

## Status

This is an initial in-game-test build. The journal/Codex data packs must be
installed and enabled. Missing data is reported as unresolved and must never
be treated as completed. Do not merge the pull request until runtime tests
and in-game checks on Forever 1.60.1 have passed.
