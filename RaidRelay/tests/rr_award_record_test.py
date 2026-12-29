"""3.4.0: every award Gargul records goes to the bot from Gargul's award record, not only the ones it announces
in chat (an Award-window award to someone who left the raid never reaches guild chat), and the menu's Resend
button sends the last 36 hours of Gargul's award history again, each line stamped with its award time."""
src0 = open("rr_master_test.py").read().split('g.fire("ENCOUNTER_END"')[0].replace('lua.execute(src.replace("local', """lua.execute(r'''
Gargul = { Events = { L = {} } }
function Gargul.Events:register(id, event, fn) self.L[event] = fn return true end
function award(link, who, isOS, ago, event)
  Gargul.Events.L[event or "GL.ITEM_AWARDED"](nil, { itemLink = link, awardedTo = who, OS = isOS, timestamp = time() - (ago or 0) })
end
''')
lua.execute(src.replace("local""", 1)
exec(src0)
lines()                                                     # the two-second timer that hooks Gargul
assert g.RaidRelayDB.sendAwards and g.RaidRelayDB.v340      # 3.4.0 turns award sending on once
g.RaidRelayDB.sendAwards = False                            # someone who had it off in 3.3.0 ...
g.RaidRelayDB.v340 = None
g.fire("ADDON_LOADED", "RaidRelay")
lines()
assert g.RaidRelayDB.sendAwards is True                     # ... has it on again after the update
n = len(lines())
g.award(L(1), "Kilj Forever", False)                        # from the Award window: no raid-chat line follows
g.award(L(2), "Hubert Smith", True)                         # off spec, from the roll pane ...
g.fire("CHAT_MSG_RAID", f"{L(2)} was awarded to Hubert Smith. Congrats!")   # ... whose raid line is a repeat
g.award(L(2), "||de||", False)                              # a disenchant: the raid line handles it
g.award(L(1), "Old One", False, 13 * 3600)                  # an old award synced by someone else
assert lines()[n:] == [f"[AWARD] {L(1)} (id 101) -> Kilj Forever @1800000000",
                       f"[AWARD] {L(2)} (id 102) -> Hubert Smith (OS) @1800000000"], lines()[n:]
n = len(lines())
g.award(L(1), "Kilj Forever", True, 0, "GL.ITEM_AWARD_EDITED")    # changed to off spec afterwards
assert lines()[n:] == [f"[OS] {L(1)} (id 101) -> Kilj Forever"], lines()[n:]
# Resend: Gargul's saved history, oldest first, last 36 hours only, no disenchants
lua.execute(r'''
GargulDB = { AwardHistory = {
  a = { itemLink = "|cffa335ee|Hitem:201::::::::60|h[Helm]|h|r", awardedTo = "Lable If", OS = false, timestamp = now - 3600 },
  b = { itemLink = "|cffa335ee|Hitem:202::::::::60|h[Grips]|h|r", awardedTo = "Hots Forever", OS = true, timestamp = now - 600 },
  c = { itemLink = "|cffa335ee|Hitem:203::::::::60|h[Mask]|h|r", awardedTo = "||de||", OS = false, timestamp = now - 500 },
  d = { itemLink = "|cffa335ee|Hitem:204::::::::60|h[Old]|h|r", awardedTo = "Reza Khan", OS = false, timestamp = now - 40 * 3600 },
} }
''')
n = len(lines())
assert g.RaidRelay_ResendAwards() == 2
assert lines()[n:] == ["[AWARD] |cffa335ee|Hitem:201::::::::60|h[Helm]|h|r (id 201) -> Lable If @1799996400",
                       "[AWARD] |cffa335ee|Hitem:202::::::::60|h[Grips]|h|r (id 202) -> Hots Forever (OS) @1799999400"], lines()[n:]
g.RaidRelayDB.sendAwards = False                            # Send awards off: only the off-spec mark, as before
n = len(lines())
g.award(L(3), "Ni Hoo", False)
g.award(L(3), "Tempter Blightbone", True)
assert lines()[n:] == [f"[OS] {L(3)} (id 103) -> Tempter Blightbone"], lines()[n:]
g.SlashCmdList.RAIDRELAY("")
assert not any("failed to open" in g.chat[i] or "error" in g.chat[i].lower() for i in range(1, len(g.chat) + 1))
print("AWARD RECORD OK")
