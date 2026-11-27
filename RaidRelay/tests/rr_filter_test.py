"""RaidRelay's lines are hidden in this player's chat window (still sent); other guild chat isn't."""
import sys
exec(open("rr_gear_test.py").read().split("lua.execute(src.replace")[0])
lua.execute(r'''
filters = {}
ChatFrameUtil = { AddMessageEventFilter = function(ev, fn) filters[ev] = fn end }
''')
lua.execute(src.replace("local ADDON = ...", 'local ADDON = "RaidRelay"'))
g = lua.globals()
g.fire("ADDON_LOADED", "RaidRelay")
f = g.filters["CHAT_MSG_GUILD"]
assert g.RaidRelayDB.hideLines is False  # off by default
g.RaidRelayDB.hideLines = True
assert f is not None
for line, hidden in [("[LOOT] Drakkisath: [Tome of the Lost] (id 1)", True), ("[AWARD] [x] (id 1) -> Xel (need roll)", True),
                     ("[ROSTER] Sync (1/1): A, B @1 Prognosis", True), ("[GEAR] Xel: 1=2", True),
                     ("[TEST] RaidRelay test line from Prognosis @1", True), ("anyone want [LOOT] lol", False), ("hi guild", False)]:
    assert bool(f(None, "CHAT_MSG_GUILD", line)) == hidden, line
g.RaidRelayDB.hideLines = False
assert not f(None, "CHAT_MSG_GUILD", "[LOOT] Drakkisath: x (id 1)")
print("FILTER OK")
