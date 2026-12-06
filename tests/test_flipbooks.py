from pathlib import Path
import unittest
from lupa.lua51 import LuaRuntime
def source(rel):return (Path(__file__).resolve().parents[1]/rel).read_text("utf-8-sig")
def cell():
    l=LuaRuntime(unpack_returned_tuples=True)
    l.execute('''F={};floor=math.floor;max=math.max
      function CreateFrame()return {scripts={},Hide=function(s)s.shown=false end,
        Show=function(s)s.shown=true end,SetScript=function(s,k,f)s.scripts[k]=f end}end
      texture={GetParent=function()return {}end,SetTexCoord=function(s,...)s.uv={...}end}
      function tick(f,dt)if f.updater.scripts.OnUpdate then f.updater.scripts.OnUpdate(f.updater,dt)end end
    ''')
    s=source('Cell/Compatibility.lua');a=s.index('do\n    local function positive') if 'do\n    local function positive' in s else s.index('do\n    local function SetFlipBookFrame');b=s.index('\nlocal function Clamp',a);l.execute(s[a:b]);return l
class FlipbookTests(unittest.TestCase):
    def test_flipbook_rejects_invalid_create_without_allocating_or_looping(self):
        l=cell();l.execute('''for _,v in ipairs({0,-1,math.huge,-math.huge,"bad"})do
          assert(F.CreateFlipBook(texture,v,8,8,32)==nil)end
          assert(F.CreateFlipBook(texture,0/0,8,8,32)==nil)
          assert(F.CreateFlipBook(texture,2,1.5,8,32)==nil)
          assert(F.CreateFlipBook(texture,2,1,1,32)==nil)''')
    def test_flipbook_valid_frames_stop_wrap_and_large_elapsed(self):
        l=cell();l.execute('''for _,n in ipairs({32,52})do
          local f=assert(F.CreateFlipBook(texture,2,8,8,n,true));assert(f:Play())
          tick(f,2/n);assert(f.data.currentFrame==2)
          tick(f,2-2/n);assert(f.data.currentFrame==1)
          tick(f,1000000000);assert(f.data.currentFrame==1 and f.updater.shown)
          f:Stop();assert(not f.updater.shown and f.updater.scripts.OnUpdate==nil)
          local g=F.CreateFlipBook(texture,2,8,8,n,false);g:Play();tick(g,2)
          assert(g.data.currentFrame==n and g.updater.scripts.OnUpdate==nil)
        end''')
    def test_flipbook_setter_is_atomic_and_play_recovers(self):
        l=cell();l.execute('''local f=F.CreateFlipBook(texture,2,8,8,52);f:Play();tick(f,.5)
          assert(not f:SetDuration(0));assert(f.data.duration==2 and f.data.currentFrame==14)
          assert(not f:SetRows(1));assert(f.data.rows==8)
          assert(f:SetDuration(nil));assert(f:SetFrames(32));assert(f:SetDuration(4));assert(f:Play())
          tick(f,1);assert(f.data.currentFrame==9)
          f.data.duration=0;tick(f,.01);assert(f.updater.scripts.OnUpdate==nil)''')

if __name__=="__main__":unittest.main()
