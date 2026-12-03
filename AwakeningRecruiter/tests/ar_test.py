"""Runs Awakening Recruiter against a fake WoW client. pip install lupa; python3 ar_test.py ../AwakeningRecruiter.lua"""
import sys
from lupa import lua51
L = lua51.LuaRuntime(unpack_returned_tuples=True)
L.execute(r'''
local function stub() local t = {}; return setmetatable(t, {__index=function(_, k) return function() return t end end}) end
function CreateFrame(kind, name)
  local f = setmetatable({}, {__index=function(t,k) return function() return 10 end end})
  local scripts = {}
  f.SetScript=function(s,n,fn) scripts[n]=fn end; f.GetScript=function(s,n) return scripts[n] end
  f.RegisterEvent=function() end; f.UnregisterEvent=function() end
  f.CreateFontString=function() local fs=stub(); fs.SetText=function(_,t) fs.t=t end; fs.GetText=function() return fs.t or "" end; fs.GetStringWidth=function() return 50 end; return fs end
  f.CreateTexture=function() return stub() end
  f.shown=false; f.Show=function(s) s.shown=true; if scripts.OnShow then scripts.OnShow(s) end end; f.Hide=function(s) s.shown=false end
  f.IsShown=function(s) return s.shown end; f.SetShown=function(s,v) if v then s:Show() else s:Hide() end end
  f.GetChecked=function(s) return s.checked end; f.SetChecked=function(s,v) s.checked=v end
  f.text=""; f.SetText=function(s,t) s.text=t end; f.GetText=function(s) return s.text end; f.HasFocus=function() return false end
  f.scripts=scripts
  if name then _G[name]=f end
  if kind=="Frame" and not name then table.insert(allFrames, f) end
  return f
end
allFrames = {}
UIParent = stub(); Minimap = stub(); UISpecialFrames = {}; FriendsFrame = stub()
RAID_CLASS_COLORS = {DRUID={colorStr="ffff7c0a"}, HUNTER={colorStr="ffaad372"}, SHAMAN={colorStr="ff0070dd"}}
function FauxScrollFrame_Update() end; function FauxScrollFrame_GetOffset() return 0 end; function FauxScrollFrame_OnVerticalScroll() end
now = 1000; function GetTime() return now end
function time() return 5000 end
function date() return "x" end
function tinsert(t,v) table.insert(t,v) end
function wipe(t) for k in pairs(t) do t[k]=nil end end
function UnitName() return "Prognosis" end
function UnitFactionGroup() return "Horde" end
function CanGuildInvite() return true end
C_Timer = { NewTicker=function(_, fn) ticker=fn end, After=function(_, fn) laterCalls=(laterCalls or 0)+1; fn() end }
sentWho = {}; whoResults = {}
C_FriendList = { SendWho=function(f) table.insert(sentWho, f) end, SetWhoToUi=function() end,
  GetNumWhoResults=function() return #whoResults end, GetWhoInfo=function(i) return whoResults[i] end }
whispers = {}
function SendChatMessage(msg, kind, lang, target) table.insert(whispers, {msg, kind, target}) end
''')
L.execute(open(sys.argv[1]).read().replace("local ADDON = ...", "local ADDON = 'AwakeningRecruiter'"))
L.execute(r'''
local T = AwakeningRecruiter_Test
for _, f in ipairs(allFrames) do end
-- find the event frame: the one with OnEvent
evf = nil
''')
r = L.execute(r'''
local T = AwakeningRecruiter_Test
-- grab the event handler via a fresh frame search
return T
''')
L.execute(r'''
local T = AwakeningRecruiter_Test
local d = T.DB()
assert(d.classes.DRUID and d.classes.HUNTER and not d.classes.SHAMAN, "default classes")
-- sweep: 3 classes x (60, 55-59)
T.SearchNext()
local q, pos = T.queue()
assert(#q == 4 and pos == 1, "queue "..#q)
assert(sentWho[1] == 'c-"Hunter" 60-60', sentWho[1])
-- results: 2 unguilded, 1 guilded, me
whoResults = {
  {fullName="Treeguy", fullGuildName="", level=60, filename="DRUID", area="Orgrimmar"},
  {fullName="Bearman-Realm", fullGuildName="", level=60, filename="DRUID", area="Felwood"},
  {fullName="Guildy", fullGuildName="Other Guild", level=60, filename="DRUID", area="Orgrimmar"},
  {fullName="Prognosis", fullGuildName="", level=60, filename="MAGE", area="Orgrimmar"},
}
T.OnWhoResults()
assert(#T.results() == 2, "two found "..#T.results())
print(T.status())
-- whisper with cooldown
now = 2000
T.Whisper(T.results()[1])
assert(#whispers == 1 and whispers[1][3] == "Bearman-Realm", "whisper target")
assert(whispers[1][1]:find("Hey Bearman!") and whispers[1][1]:find("Feral tank"), whispers[1][1])
assert(#whispers[1][1] <= 255)
T.Whisper(T.results()[2]) -- inside cooldown: refused
assert(#whispers == 1, "cooldown")
now = 2004; T.Whisper(T.results()[2]); assert(#whispers == 2)
assert(d.contacted["Bearman"] and d.contacted["Treeguy"], "remembered")
assert(T.Fill("Hi {first}, {name}!", {name="Thrall Saurfang-Realm", class="DRUID"}) == "Hi Thrall, Thrall Saurfang!", T.Fill("Hi {first}, {name}!", {name="Thrall Saurfang-Realm", class="DRUID"}))
-- mark/unmark by hand
local other = {name="Outsider", class="HUNTER", level=60}
T.ToggleMarked(other); assert(d.contacted["Outsider"] and d.contacted["Outsider"].via == "marked", "marked")
T.ToggleMarked(other); assert(not d.contacted["Outsider"], "unmarked")
-- hide messaged
d.hideContacted = true; assert(#T.Visible() == 0); d.hideContacted = false
-- cap: 50 results -> race split
now = 3000
T.SearchNext()
whoResults = {}
for i=1,50 do whoResults[i] = {fullName="P"..i, fullGuildName=(i%2==0) and "G" or "", level=58, filename="DRUID", area="X"} end
T.OnWhoResults()
local q2, pos2 = T.queue()
assert(#q2 == 8, "race split added 4: "..#q2)
assert(T.queue()[3].race == "Orc")
print(T.status())
-- secret names
local secret = {}
function issecretvalue(v) return v == secret end
now = 4000; T.SearchNext(); whoResults = {{fullName=secret, fullGuildName=secret, level=60, filename="DRUID"}}; T.OnWhoResults()
print(T.status())
issecretvalue = nil
-- timeout path
now = 5000; T.SearchNext(); now = 5010; ticker(); print(T.status())
-- UI: build the window, click through every view
AwakeningRecruiter_Toggle()
local f = AwakeningRecruiterFrame
assert(f.shown, "window shown")
for _, tab in ipairs(f.tabs) do tab.scripts.OnClick() end
f.tabs[1].scripts.OnClick()
-- the minimap button
-- cooldown re-enables the buttons by itself (a timer refreshes the list)
assert(laterCalls and laterCalls > 0, "cooldown timer scheduled")
print("UI OK")
print("ALL OK")
''')
