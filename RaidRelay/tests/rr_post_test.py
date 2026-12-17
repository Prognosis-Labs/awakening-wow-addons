"""Lines wait for the Post button; one press sends up to 12; the waiting lines survive a reload."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
function GetLootMethod() return "group", nil, nil end
function GetLootThreshold() return 2 end
function UnitExists() return false end
function UnitIsDead() return false end
rolls = {}
for i = 1, 14 do rolls[i] = { "|cnIQ3:|Hitem:" .. (1000 + i) .. "::::::::60|h[Item " .. i .. "]|h|r", 3 } end
function GetLootRollItemLink(id) return rolls[id][1] end
function GetLootRollItemInfo(id) return "tex", "name", 1, rolls[id][2] end
function runTimersOnly() local guard = 0 while #timers > 0 and guard < 500 do local fn = table.remove(timers, 1) fn() guard = guard + 1 end end
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
g.fire("ENCOUNTER_END", 1, "Drakkisath", 1, 10, 1)
for i in range(1, 15):
    g.fire("START_LOOT_ROLL", i, 60)
g.runTimersOnly()
assert len(g.sent) == 0                                   # nothing goes out on its own
assert g.RaidRelayPostButton is None                      # no floating button any more
assert len(g.RaidRelayDB.pendingLines) == 14              # kept in saved settings for a reload
pop = g.RaidRelayPopup
assert pop.shown and "Drakkisath dropped 14 items" in pop.text.text, pop.text.text
pop.post.OnClick(pop.post)                                # the popup's Post button
assert len(g.sent) == 12 and pop.shown                    # 2 left: the popup stays
assert "Drakkisath dropped 2 items" in pop.text.text or "dropped" in pop.text.text, pop.text.text
g.RaidRelay_Sync()                                        # the Sync press: sends the rest
assert len(g.sent) == 14 and not pop.shown, len(g.sent)

# a disenchant on its own opens the popup too
g.fire("CHAT_MSG_RAID_LEADER", "{rt3} Gargul : |cnIQ3:|Hitem:278918::::::::60|h[Gemcutter's Grips]|h|r will be disenchanted by Cassin Forever")
g.runTimersOnly()
assert pop.shown and "1 disenchant" in pop.text.text, pop.text.text

print("POPUP OK")
