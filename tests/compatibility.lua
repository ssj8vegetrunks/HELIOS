-- Run from repository root, without ComputerCraft's JSON API.
textutils = {}
peripheral = { getType = function(name) if name == "speaker_0" then return "speaker" end end }
local compat = dofile("src/runtime/platform.lua")
local function check(cond, message) assert(cond, message) end
local function read(path)
    local f = assert(io.open(path, "rb"))
    local data = f:read("*a"); f:close(); return data
end
local decoded = compat.decodeJSON([=[{"sha":"ba3c66b472fbf8089d78ae404cff3b7ae182723b","a":[true,false,null,1.25e2],"unicode":"\u0041\u00e9\uD83D\uDE00","escape":"a\n\"b","obj":{}}]=])
check(#decoded.sha == 40, "SHA")
check(decoded.a[1] == true and decoded.a[2] == false and decoded.a[3] == compat.null and decoded.a[4] == 125, "array")
check(decoded.unicode == "A" .. string.char(195,169,240,159,152,128), "Unicode")
check(decoded.escape == 'a\n"b', "escaped string")
check(type(decoded.obj) == "table", "empty object")
for _, bad in ipairs({"[1,]","{","{\"x\":1,\"x\":2}","01","1e","true false","\"\\uD800\"","\"\\z\"","{\"x\":null,}"}) do
    check(not pcall(compat.decodeJSON,bad),"accepted invalid JSON: " .. bad)
end
local packages = compat.decodeJSON(read("packages/manifest.json"))
check(packages.core_version == "1.6.0-alpha.63" and #packages.packages.core.files > 0,"package manifest")
local modules = compat.decodeJSON(read("module-pack/manifest.json"))
check(modules.schema_version == 1 and #modules.modules > 0,"module manifest")
check(compat.hasType("speaker_0","speaker") and not compat.hasType("speaker_0","monitor") and not compat.hasType("absent","speaker"),"legacy peripheral types")
textutils.unserializeJSON = function(value) return { native = value } end
check(compat.decodeJSON("native").native == "native","native JSON path")
peripheral.hasType = function(name, kind) return name == "native" and kind == "speaker" end
check(compat.hasType("native","speaker") and not compat.hasType("speaker_0","speaker"),"native peripheral path")
print("HELIOS compatibility checks passed")

local samples = { fuel=4, calibration=3, stale=1, keep=7 }
local removed = {}
check(compat.prune(samples, function(key) return key ~= "keep" end,
    function(key) removed[key] = true end) == 3, "pruned sample count")
check(samples.keep == 7 and samples.fuel == nil and removed.fuel and removed.calibration and removed.stale,
    "retained and removed samples")
check(compat.prune(samples, function() return true end) == 1 and next(samples) == nil, "prune final key")
print("Legacy table cleanup checks passed")
