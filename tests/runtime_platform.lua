-- Runtime contract tests, runnable without Minecraft (including legacy LuaJ).
local runtime = dofile("src/runtime/platform.lua")
local function noop() end
local function api(names)
    local result = {}
    for name in names:gmatch("%S+") do result[name] = noop end
    return result
end
local function mock()
    local t = api("write clear clearLine getSize getCursorPos setCursorPos getCursorBlink setCursorBlink setBackgroundColor getBackgroundColor setTextColor getTextColor isColor scroll blit setPaletteColor")
    return {
        luaVersion="Lua 5.2", host="mock", unpack=noop, table={unpack=noop},
        term={ current=function() return t end, redirect=noop },
        os=api("version epoch pullEvent pullEventRaw queueEvent startTimer getComputerID"),
        fs=api("open exists isDir list makeDir delete move copy combine getDir getFreeSpace"),
        peripheral=api("getNames getType getMethods wrap call isPresent hasType"),
        textutils=api("serialize unserialize unserializeJSON"),
        bit32=runtime.selectBitwise(nil,nil),
        rednet=api("open close isOpen send broadcast"),
        shell=api("run"), http=api("get"),
    }
end
local function provider(report, id)
    for _, entry in ipairs(report.capabilities) do
        if entry.id==id then return entry.provider end
    end
    error("unknown capability " .. id)
end
local modern=mock()
local report=runtime.inspect(modern)
assert(report.ready and report.profile=="NATIVE" and #report.provisions==0)
local legacy=mock()
legacy.luaVersion="Lua 5.1"
legacy.textutils.unserializeJSON=nil
legacy.peripheral.hasType=nil
legacy.table.unpack=nil
legacy.term.current().getCursorBlink=nil
legacy.term.current().setPaletteColor=nil
report=runtime.inspect(legacy)
assert(report.ready and report.profile=="LEGACY" and #report.provisions==4)
assert(provider(report,"json")=="bundled" and provider(report,"unpack")=="bundled")
assert(provider(report,"cursor_blink")=="bundled" and provider(report,"palette")=="missing")
assert(legacy.textutils.unserializeJSON==nil and legacy.peripheral.hasType==nil)
legacy.os.epoch=nil
report=runtime.inspect(legacy)
assert(not report.ready and report.profile=="BLOCKED" and report.missing[1]=="utc_clock")
assert(not pcall(runtime.requireReady, report))
assert(runtime.inspect(legacy,"bootstrap").ready)
legacy.http=nil
assert(not runtime.inspect(legacy,"bootstrap").ready)
modern.http=nil
assert(runtime.inspect(modern).ready and not runtime.inspect(modern,"bootstrap").ready)
modern.bit32=nil
local recovered=runtime.inspect(modern)
assert(recovered.ready and recovered.profile=="LEGACY" and provider(recovered,"bitwise")=="bundled")
-- Shell is program-scoped on old CraftOS; module loads see _G.
local headless=mock()
headless.shell=nil
assert(runtime.inspect(headless,"runtime").ready)
assert(provider(runtime.inspect(headless,"runtime"),"shell")=="missing")
assert(not runtime.inspect(headless,"bootstrap").ready)
local originalShell=shell
shell=nil
assert(provider(runtime.inspect(nil,"runtime"),"shell")=="missing")
assert(provider(runtime.inspect(nil,"runtime",{shell={run=noop}}),"shell")=="native")
assert(shell==nil,"context must not patch global shell")
shell=originalShell
local blank=runtime.inspect({})
assert(not blank.ready and #blank.missing>5)
local unpacker=table.unpack or unpack
if unpacker then
    local before=table.unpack
    table.unpack=nil
    if unpack then
        local a,b=runtime.unpack({1,2,3},2,3)
        assert(a==2 and b==3 and table.unpack==nil)
    end
    table.unpack=before
end
local output={}
runtime.printReport(report,function(s) output[#output+1]=s end)
assert(table.concat(output," "):find("BLOCKED",1,true))
print("Runtime contract: modern, legacy, blocked, offline, bootstrap and read-only checks passed")
