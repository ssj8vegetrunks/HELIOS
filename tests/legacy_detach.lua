-- Legacy LuaJ regression: detach devices and expire authority peers.
local nativeDofile = dofile
dofile = function(path)
    if path:sub(1,8) == "/helios/" then path = "src/" .. path:sub(9) end
    return nativeDofile(path)
end
local stored, present = 100, true
peripheral = {
    isPresent = function() return present end,
    getMethods = function() return {"getEnergyStored", "getMaxEnergyStored"} end,
    call = function(_, method) return method == "getEnergyStored" and stored or 1000 end
}
local tick=0
os.epoch = function() tick=tick+1000; return tick end
local adapter = dofile("module-pack/universal_energy/storage_adapter.lua")
local device = {name="legacy_battery",category="battery",types={"energy"}}
local cfg = {unit="FE"}
local first = adapter.readAll({device},cfg)
assert(#first==1 and first[1].stored==100)
stored=120
local second=adapter.readAll({device},cfg)
assert(second[1].net==1)
present=false
assert(#adapter.readAll({},cfg)==0)
present=true
stored=500
local reattached=adapter.readAll({device},cfg)
assert(reattached[1].net==nil,"stale battery sample must be cleared")
local r=dofile("src/mainframe/reactor_governor.lua")
local rm=r.new();rm.reactors.a={};rm.reactors.b={}
r.evaluateAll(rm,{},{},{},{})
assert(next(rm.reactors)==nil,"reactor memory not cleared")
local t=dofile("src/mainframe/turbine_governor.lua")
local tm=t.new();tm.turbines.a={};tm.turbines.b={}
t.evaluateAll(tm,{},{},{})
assert(next(tm.turbines)==nil,"turbine memory not cleared")
local a=dofile("src/core/mainframe_authority.lua")
local state=a.new("auto",1)
state.peers.a={lastSeen=0};state.peers.b={lastSeen=0};state.peers.keep={lastSeen=9}
assert(a.expire(state,10,5) and state.peers.a==nil and state.peers.b==nil and state.peers.keep)
print("Legacy detach and peer expiry checks passed")
