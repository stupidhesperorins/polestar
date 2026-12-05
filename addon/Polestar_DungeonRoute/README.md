# Polestar Dungeon Route

An optional extension that adds a **dungeon-only route mode inside the
existing Polestar guide window**. It does not open a second window and does not
replace or redesign Polestar's normal guide mode. It requires the matching
Polestar build and uses only the documented `Polestar.API` surface.

## Install for in-game testing

1. Download the ZIP for the `feature/dual-mainline-companion-addon` branch.
2. Back up the existing `World of Warcraft/_retail_/Interface/AddOns/Polestar`
   folder.
3. Copy the ZIP's `addon/Polestar` folder into
   `World of Warcraft/_retail_/Interface/AddOns/`, replacing the existing
   `Polestar` folder.
4. Copy the ZIP's `addon/Polestar_DungeonRoute` folder into the same
   `AddOns` directory.
5. Keep your existing Codex / dungeon data-pack addons installed and enabled.
6. Enable **Polestar** and **Polestar Dungeon Route**, then reload the UI.
7. In the original Polestar guide window, use the **副本** control beside the
   step navigation to switch into dungeon-only mode. Use it again to return
   to the original guide.

## In-window behavior

- The original Polestar guide window remains the only guide window.
- The **副本** control switches between the original guide and the dungeon-only
  route view.
- The dungeon selector is a dropdown inside that same window. It lists only
  dungeons with tasks for the character's detected faction.
- Selecting a dungeon manually recalculates its progress from the current
  quest log, completion history, mandatory prerequisites and follow-ups.
- Once all required tasks for the selected dungeon are complete, the route
  advances to the next applicable dungeon. Optional any-of alternatives do
  not all need to be completed.
- Accepted quests remain tracked after a level-up. Class-only quests are
  excluded. Missing required data remains unresolved and blocks progression.
- The original guide mode and its UI remain available and unchanged.

## In-game test checklist

1. Confirm the **副本** control appears in the original guide window, not in a
   separate popup.
2. Open the dropdown and confirm it lists only dungeons applicable to the
   character's faction; manually select a different dungeon.
3. Confirm the selected dungeon's task list reflects current quest-log and
   completion progress.
4. Confirm dungeon quests, mandatory follow-ups and outdoor prerequisites are
   visible; class-specific quests should not appear.
5. Confirm optional chain candidates and any-of prerequisites are labelled
   as optional alternatives.
6. Accept a prerequisite or dungeon quest and verify it remains tracked after
   a level-up.
7. Complete one task while another required task remains open. The selected
   dungeon must not advance.
8. Complete every required task and prerequisite. Only then should the route
   advance to the next applicable dungeon.
9. After the last applicable dungeon is complete, confirm the terminal message
   appears and no more tasks are recommended.

If dungeon data is unavailable, check that Polestar's Dungeons option and the
Codex / dungeon data packs are enabled. Missing journal or Codex records are
shown as unresolved and must never be treated as completed.

This is a draft test build. Automated runtime tests and in-game verification
on Forever 1.60.1 are still required before merging.
