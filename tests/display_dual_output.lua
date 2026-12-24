local originalDofile = dofile
dofile = function(path)
    if path:sub(1,8) == "/helios/" then path = "src/" .. path:sub(9) end
    return originalDofile(path)
end
table.unpack = table.unpack or unpack -- Standalone LuaJ harness; CraftOS provides table.unpack.
local function surface(width, height)
    return {
        write=function() end, blit=function() end, clear=function() end, clearLine=function() end,
        getCursorPos=function() return 1,1 end, setCursorPos=function() end,
        setCursorBlink=function() end, getCursorBlink=function() return false end,
        isColor=function() return true end, getSize=function() return width,height end,
        scroll=function() end, setTextColor=function() end, getTextColor=function() return 1 end,
        setBackgroundColor=function() end, getBackgroundColor=function() return 2 end,
        setPaletteColor=function() end, getPaletteColor=function() return 0,0,0 end,
        getTextScale=function() return 0.5 end, setTextScale=function() end,
    }
end
local native, monitor = surface(51,19), surface(57,38)
local current = native
term = {
    current=function() return native end,
    redirect=function(target) current=target; return native end,
    getSize=function() return current.getSize() end,
}
peripheral = {
    getNames=function() return {"left"} end,
    getType=function() return "monitor" end,
    wrap=function() return monitor end,
}
local display = dofile("src/core/display.lua")
display.start({ui={monitorTextScale=0.5}})
local w,h = term.getSize()
assert(w==51 and h==19, "mirrored built-in canvas must fit the native terminal")
w,h = display.monitorSize()
assert(w==57 and h==38, "custom monitor canvas must expose monitor dimensions")
display.useMonitors(); w,h=term.getSize()
assert(w==57 and h==38, "monitor-only output must use the large canvas")
display.useNative(); w,h=term.getSize()
assert(w==51 and h==19, "native output must restore compact terminal dimensions")
print("dual display tests passed")

-- Simulate legacy devices without cursor-blink getters or optional palette methods.
display.stop()
native.getCursorBlink, monitor.getCursorBlink = nil, nil
native.setPaletteColor, native.getPaletteColor = nil, nil
monitor.setPaletteColor, monitor.getPaletteColor = nil, nil
local nativeBlink, monitorBlink
native.setCursorBlink = function(value) nativeBlink = value end
monitor.setCursorBlink = function(value) monitorBlink = value end
display = dofile("src/core/display.lua")
display.start({ui={monitorTextScale=0.5}})
assert(display.count()==1, "legacy monitor recognized")
assert(current.getCursorBlink()==false, "legacy default blink")
current.setCursorBlink(true)
assert(nativeBlink==true and monitorBlink==true and current.getCursorBlink()==true, "legacy mirrored blink")
display.useMonitors()
current.setCursorBlink(false)
assert(nativeBlink==true and monitorBlink==false and current.getCursorBlink()==false, "monitor-only blink")
current.setPaletteColor(1,0,0,0)
assert(current.getPaletteColor(1)==nil, "optional monitor palette")
display.useMirrored()
current.setPaletteColor(1,0,0,0)
assert(current.getPaletteColor(1)==nil, "optional native palette")
assert(display.refresh()==1, "legacy monitor refresh")
print("legacy display tests passed")
