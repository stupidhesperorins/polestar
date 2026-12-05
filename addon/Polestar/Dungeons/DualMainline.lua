-- The two independent progression tracks: dungeon quests and the character's
-- current class quest chain. This is a live model, not a replacement leveling
-- guide: each track is evaluated on its own, so an unavailable dungeon never
-- suppresses class work (and vice versa). The guide engine remains responsible
-- for quest state, navigation arrows, map pins and tracking.
--
-- Public API:
--   Dungeons.DualMainline.Model() -> { level, class, dungeon } | nil
-- Completed quests are omitted from tasks on every read, so turn-ins disappear
-- without maintaining a second, stale completion database.

local ADDON, ns = ...
local Dungeons = ns.Dungeons
local Dual = {}
Dungeons.DualMainline = Dual

local type, pairs, ipairs = type, pairs, ipairs
local sort = table.sort

local function questState(id)
 local C = ns.Compat
 if not (C and type(id) == "number") then return "unknown" end
 local ok, done = pcall(C.IsQuestCompleted, id)
 if ok and done then return "done" end
 ok, done = pcall(C.IsOnQuest, id)
 if ok and done then return "active" end
 return "available"
end

local function guideForClass(player)
 local E, G, CQ = ns.Engine, ns.Guides, ns.QoL and ns.QoL.ClassQuests
 if not (G and G.Get and G.List and G.GuideMatches and E and E.GetGuideState) then return nil end
 local tabs = E.GetTabs and E.GetTabs() or {}
 for _, tab in ipairs(tabs) do
  if tab.category == "Class" then
   local g = G.Get(tab.guideId)
   if g and G.GuideMatches(g, player) and E.GetGuideState(g.id) ~= "done" then return g, "active" end
  end
 end
 local ready = CQ and CQ.Ready and CQ.Ready() or {}
 if ready[1] then return ready[1], "ready" end
 for _, h in ipairs(G.List()) do
  if h.category == "Class" and G.GuideMatches(h, player) and E.GetGuideState(h.id) == "started" then
   local g = G.Get(h.id)
   if g then return g, "active" end
  end
 end
 return nil
end

local function classTrack(player)
 local g, status = guideForClass(player)
 local track = { status = "unavailable", title = "Class quests", tasks = {}, remaining = 0 }
 if not g then return track end
 track.status, track.title, track.guideId = status, g.title or g.id, g.id
 local seen = {}
 for _, step in ipairs(g.steps or {}) do
  if not step.only or ns.Guides.Matches(step.only, player) then
   for _, goal in ipairs(step.goals or {}) do
    if goal.t == "accept" and goal.quest and not goal.optional and (not goal.only or ns.Guides.Matches(goal.only, player)) then
     local id = goal.quest
     if not seen[id] then
      seen[id] = true
      local state = questState(id)
      if state ~= "done" then
       track.tasks[#track.tasks + 1] = {
        quest = id, title = goal.title or goal.questTitle or tostring(id),
        state = state, map = goal.map, x = goal.x, y = goal.y,
       }
      end
     end
    end
   end
  end
 end
 track.remaining = #track.tasks
 if track.remaining == 0 then track.status = "complete" end
 return track
end

local function dungeonTrack(player)
 local track = { status = "unavailable", title = "Dungeon quests", tasks = {}, choices = {}, remaining = 0 }
 if not (Dungeons.IsEnabled and Dungeons.IsEnabled() and Dungeons.List and Dungeons.PickupPlan and Dungeons.OfferLevel) then
  track.reason = "disabled"
  return track
 end
 local side = player.faction == "Alliance" and "A" or player.faction == "Horde" and "H" or nil
 if not side then track.reason = "faction"; return track end
 local level = player.level or 1
 for _, d in ipairs(Dungeons.List()) do
  local low, high = d.floor or d.minLevel, d.maxLevel
  local count = d.quests and d.quests[side] or 0
  -- The page's floor and max level describe the dungeon run, not every
  -- quest's pickup window. PickupPlan(key, true) applies each quest's own
  -- minimum and OfferLevel rules; filtering the whole dungeon by its floor
  -- would hide lower-level quests that are still available before that run.
  if d.kind == "dungeon" and count > 0
   and not (Dungeons.EnemyCapital and Dungeons.EnemyCapital(d.key, side)) then
   local plan, reason = Dungeons.PickupPlan(d.key, true)
   if plan then
    local tasks = {}
    for _, t in ipairs(plan.take or {}) do
     local q = t.quest
     if q then
      local state = questState(q.id)
      if state ~= "done" then
       tasks[#tasks + 1] = { quest = q.id, title = q.title, state = state, dungeon = d.key, giver = t.giver }
      end
     end
    end
    for _, q in ipairs(plan.carried or {}) do
     if questState(q.id) ~= "done" then
      tasks[#tasks + 1] = { quest = q.id, title = q.title, state = "active", dungeon = d.key }
     end
    end
    if #tasks > 0 then
     local distance
     if d.entrance and ns.TravelCost then
      local ok, value = pcall(ns.TravelCost, nil, d.entrance, true)
      if ok and type(value) == "number" then distance = value end
     end
     track.choices[#track.choices + 1] = {
      key = d.key, title = d.name, level = low, maxLevel = high,
      tasks = tasks, remaining = #tasks, distance = distance,
      waiting = #(plan.waiting or {}),
     }
    end
   elseif reason and reason ~= "nothing" then
    track.reason = track.reason or reason
   end
  end
 end
 sort(track.choices, function(a, b)
  if a.remaining ~= b.remaining then return a.remaining > b.remaining end
  local ag, bg = math.abs(level - a.level), math.abs(level - b.level)
  if ag ~= bg then return ag < bg end
  local ad, bd = a.distance or math.huge, b.distance or math.huge
  if ad ~= bd then return ad < bd end
  return a.key < b.key
 end)
 local best = track.choices[1]
 if best then
  track.status, track.title = "ready", best.title
  track.dungeon, track.tasks, track.remaining = best.key, best.tasks, best.remaining
 else
  track.status = "unavailable"
  track.reason = track.reason or "no-available-quests"
 end
 return track
end

function Dual.Model()
 local C = ns.Compat
 if not (C and C.GetPlayerInfo) then return nil end
 local ok, player = pcall(C.GetPlayerInfo)
 if not (ok and type(player) == "table") then return nil end
 return { level = player.level, class = classTrack(player), dungeon = dungeonTrack(player) }
end

-- Open both native guides in separate tabs. Each remains an ordinary Polestar
-- guide, so its existing arrow, map pins, quest tracking and completion logic
-- continue to work without inventing a second navigation engine.
function Dual.Open()
 local model = Dual.Model()
 if not model then return false, "player" end
 local opened = {}
 local E = ns.Engine
 if model.class.guideId and E and E.OpenTab then
  opened.class = E.OpenTab(model.class.guideId, false) and true or false
 end
 if model.dungeon.dungeon and Dungeons.PickUp then
  opened.dungeon = Dungeons.PickUp(model.dungeon.dungeon) and true or false
 end
 if opened.class or opened.dungeon then
  ns.Set("ui.shown", true)
  return true, opened
 end
 return false, "nothing"
end

ns.RegisterCommand("dual", function()
 local ok, result = Dual.Open()
 if not ok then
  ns.Print(ns.L["Nothing to pick up"])
 end
end)
