# Polestar Dual Mainline

An optional extension that adds an automatic **dungeon + class dual-mainline
view inside the existing Polestar guide window**. It does not open a second
window or replace Polestar's normal guide mode. It requires the matching
Polestar build and reads the character's class, race, faction, level and quest
state automatically.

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
6. Enable **Polestar** and **Polestar Dual Mainline**, then reload the UI.
7. In the original Polestar guide window, use the **双主线** control beside the
   step navigation to open the combined view. Use it again to return to the
   original guide.

## In-window behavior

- The original Polestar guide window remains the only guide window.
- The **双主线** control switches between the original guide and the combined
  route view.
- The panel displays two independent sections together: **副本任务主线** and
  **职业任务主线**. Completing one track never marks the other complete.
- The class track automatically selects a matching class guide for the
  character's class, race and faction; completed quests disappear as the
  quest state changes.
- The dungeon selector is a dropdown inside that same window. It lists only
  dungeons with tasks for the character's detected faction.
- Selecting a dungeon manually recalculates its progress from the current
  quest log, completion history, mandatory prerequisites and follow-ups.
- Navigation follows the required quest chain before unrelated tasks. An
  accepted outdoor task remains the target while its linked next step is
  blocked. As soon as that chain unlocks its next required step, navigation
  moves forward; if the unlocked step is marked as inside the dungeon, the
  target becomes that dungeon's entrance immediately.
- Unrelated available quests do not interrupt an active chain when a
  required successor is known but still blocked. If the active task has no
  pending required successor, an independent available task in the same
  dungeon may be handled next. When there is no active task, the route selects
  a required task that is currently available.
- An available outdoor task points to its pickup NPC; an inside-dungeon
  task points to the selected dungeon's entrance. Once a task is ready to turn
  in, navigation uses its finish NPC/location rather than sending the player
  back to the original giver. The panel marks the chosen row as **当前导航**.
- The selected dungeon never changes while any required task in it remains
  unfinished or unresolved. Only after all required tasks are complete does
  the route advance to the next applicable dungeon. Optional any-of alternatives
  do not all need to be completed.
- Accepted quests remain tracked after a level-up. Class-only quests are
  excluded. Missing required data blocks automatic navigation and progression.
- The original guide mode and its UI remain available and unchanged.

## In-game test checklist

1. Confirm the **双主线** control appears in the original guide window, not in a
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
7. Accept one required quest while another required quest is available. The
   navigation target should move to the next available task in the same dungeon.
8. Unlock an inside-dungeon follow-up and confirm navigation points to the
   selected dungeon's entrance; an outdoor giver should instead receive a map
   target.
9. Leave a series follow-up blocked by an unfinished prerequisite. Confirm the
   route does not skip ahead to it or switch dungeons.
10. Complete every required task and prerequisite. Only then should the route
    advance to the next applicable dungeon.
11. After the last applicable dungeon is complete, confirm the terminal message
    appears and no more tasks are recommended.

If dungeon data is unavailable, check that Polestar's Dungeons option and the
Codex / dungeon data packs are enabled. Missing journal or Codex records are
shown as unresolved and must never be treated as completed.

This is a draft test build. Automated runtime tests and in-game verification
on Forever 1.60.1 are still required before merging.
