-- Master SCRAM state and persistence regression tests (Lua 5.1 compatible).
local dirs={}
local failPath
fs={
    exists=function(path) return dirs[path]==true end,
    makeDir=function(path)
        if failPath and path:find(failPath,1,true) then error("mock full disk") end
        dirs[path]=true
    end,
    list=function(path)
        local entries={}
        for name in pairs(dirs) do
            local entry=name:match("^"..path:gsub("%-","%%-").."/([^/]+)$")
            if entry then entries[#entries+1]=entry end
        end
        return entries
    end,
    delete=function(path)
        local remove={}
        for name in pairs(dirs) do
            if name==path or name:sub(1,#path+1)==path.."/" then remove[#remove+1]=name end
        end
        for _,name in ipairs(remove) do dirs[name]=nil end
    end
}
local module=dofile("src/core/master_scram.lua")
local function enumerate(add)
    add("reactor","BigReactors-Reactor_0")
    add("turbine","Turbine_0")
    add("guardian","guardian:draconic-37")
end
local s=module.new()
assert(s.phase=="normal" and not module.blocked(s))
assert(not module.start(s,0),"direct initiation must fail")
assert(module.arm(s,0))
assert(module.start(s,1))
assert(module.remaining(s,1)==5)
assert(module.remaining(s,5.9)==1)
assert(module.advance(s,5.9,enumerate)==nil)
assert(module.abort(s,5.9))
assert(not fs.exists("/helios/data/master-scram"))
assert(module.new().phase=="normal")
assert(module.arm(s,10))
assert(module.advance(s,25,enumerate)=="disarmed")
assert(not module.start(s,25))
assert(module.arm(s,30) and module.start(s,31))
assert(not module.start(s,32),"repeated initiation cannot extend the countdown")
assert(not module.abort(s,36),"deadline cannot be aborted")
assert(module.advance(s,36,enumerate)=="latched")
assert(module.blocked(s))
assert(module.summary(s,36).status=="progress")
assert(module.summary(s,36).total==3)
assert(not module.armReset(s,36))
module.beginPoll(s)
module.result(s,"reactor","BigReactors-Reactor_0",true)
module.result(s,"turbine","Turbine_0",true)
s.polled=true
assert(module.summary(s,37).verified==2)
assert(module.summary(s,37).status=="incomplete","missing Guardian not confirmed")
assert(not module.resume(s,37))
s=module.new()
assert(module.blocked(s) and module.summary(s,38).total==3,"latch and targets survive reboot")
module.beginPoll(s)
module.result(s,"reactor","BigReactors-Reactor_0",true)
module.result(s,"turbine","Turbine_0",true)
module.result(s,"guardian","guardian:draconic-37",true)
s.polled=true
assert(module.summary(s,39).status=="complete")
assert(module.armReset(s,39))
module.remember(s,"reactor","newly-attached")
assert(module.summary(s,40).status=="incomplete")
assert(not module.resume(s,40),"new target stops reset")
module.result(s,"reactor","newly-attached",true)
assert(module.summary(s,41).status=="complete")
assert(module.resume(s,41))
assert(module.new().phase=="normal")
-- Interrupted latch creation must stay unconfirmed after reboot.
s=module.new()
assert(module.arm(s,50) and module.start(s,51))
failPath="/ready"
assert(module.advance(s,56,enumerate)=="latched")
assert(module.summary(s,56).persistenceFault)
failPath=nil
assert(module.new().persistenceFault)
fs.delete("/helios/data/master-scram")
-- All languages include each master SCRAM key (including the hidden pirate pack).
local originalDofile=dofile
dofile=function(path)
    if path=="/helios/lang/en_us.lua" then return originalDofile("src/lang/en_us.lua") end
    return originalDofile(path)
end
local english=dofile("src/lang/en_us.lua").strings
for _,id in ipairs({"de_de","en_pi","es_es","fr_ca"}) do
    local strings=dofile("src/lang/"..id..".lua").strings
    for key in pairs(english) do
        if key:match("^scram%.") then assert(strings[key],id.." missing "..key) end
    end
end
print("Master SCRAM latch, countdown, persistence, missing-device, reset, and localization tests passed")

local width=51
term={getSize=function() return width,19 end}
colors={white=1,gray=2,black=3,red=4,orange=5}
local drawn
local gui={
    length=function(s) return #s end,
    button=function(x,y,label) return {x1=x,x2=x+#label+1,y=y} end,
    text=function(x,y,label,fg,bg,w) drawn={label=label,bg=bg,width=w} end
}
local language={
    fit=function(key,w) return english[key]:sub(1,w) end,
    get=function(key,values) return (english[key]:gsub("{(%w+)}",function(k) return tostring(values[k]) end)) end
}
local normal=module.toolbar(gui,language,{phase="normal"},true)
assert(normal.arm and not module.toolbar(gui,language,{phase="normal"},false).arm)
local armed=module.toolbar(gui,language,{phase="armed"},true)
assert(armed.start.x1>normal.arm.x2 and armed.abort.x2<armed.start.x1)
local pending=module.toolbar(gui,language,{phase="pending"},true)
assert(pending.abort.x2<armed.start.x1)
module.banner(gui,language,{phase="pending",status="pending",seconds=4})
assert(drawn.bg==colors.orange and drawn.label:find("4s") and drawn.width==51)
module.banner(gui,language,{phase="pending",status="pending",seconds=3})
assert(drawn.bg==colors.red)
local complete=module.toolbar(gui,language,{phase="latched",status="complete"},true)
local reset=module.toolbar(gui,language,{phase="latched",status="complete",resetArmed=true},true)
assert(complete.reset.x1>reset.resume.x2,"reset and resume require different touch locations")
assert(not module.toolbar(gui,language,{phase="latched",status="incomplete"},true).reset)
print("Master SCRAM touch layout and alert banner tests passed")

local calls={}
local adapter={
    setActive=function(item,active) calls[#calls+1]={item.name,active};return true,active end,
    setFlowLimit=function(item,limit) calls[#calls+1]={item.name,limit};return true,limit end
}
local reactor={name="R",active=true}
local turbine={name="T",active=true,flowRateMax=1000}
assert(not module.stopReactor(reactor,adapter,false) and #calls==0)
assert(not module.stopTurbine(turbine,adapter,false) and #calls==0)
assert(module.stopReactor(reactor,adapter,true) and reactor.active==false)
assert(module.stopTurbine(turbine,adapter,true) and turbine.active==false and turbine.flowRateMax==0)
assert(#calls==3 and calls[1][2]==false and calls[2][2]==0 and calls[3][2]==false)
assert(module.stopReactor(reactor,adapter,true) and module.stopTurbine(turbine,adapter,true) and #calls==3)
local broken={setActive=function() error("detached") end,setFlowLimit=function() return false end}
assert(not module.stopReactor({name="R",active=true},broken,true))
assert(not module.stopTurbine({name="T",active=true},broken,true))
local guardian={lastSeen=100,scramTelemetryAt=100,telemetry={state="offline",request="OFF",scramPersisted=true}}
assert(not module.checkGuardian(guardian,nil,101,20,true),"old offline data cannot prove SCRAM")
assert(not module.checkGuardian(guardian,100,101,20,true),"telemetry must follow command")
assert(module.checkGuardian(guardian,99,101,20,true))
guardian.telemetry.scramPersisted=false
assert(not module.checkGuardian(guardian,99,101,20,true),"Guardian must confirm the checkpoint")
guardian.telemetry.scramPersisted=true
guardian.telemetry.remoteTarget=100
assert(not module.checkGuardian(guardian,99,101,20,true),"saved remote generation still present")
guardian.telemetry={state="cooling",request="OFF"}
local verified,cooling=module.checkGuardian(guardian,99,101,20,true)
assert(not verified and cooling)
guardian.telemetry={state="offline",request="OFF",telemetryStale=true}
assert(not module.checkGuardian(guardian,99,101,20,true),"stale data is unverified")
assert(not module.checkGuardian(guardian,99,121,20,true),"stale connection is unverified")
print("Master SCRAM verified adapter shutdown and Guardian telemetry tests passed")
