-- Run at repository root using Lua 5.1 or later.
local file=assert(io.open("install.lua","rb"))
local source=file:read("*a");file:close()
local preamble=assert(source:match("^(.-)local BASE_URL"))
local selectChannel=assert((loadstring or load)(preamble ..
    "return branch, BRANCH_API, runtimeOnly"))
local default, url=selectChannel()
assert(default=="main" or default=="testing/public-alpha", "unexpected default")
assert(url=="https://api.github.com/repos/ssj8vegetrunks/HELIOS/commits/" ..
    default:gsub("/","%%2F"), "default resolves its own branch")
for _,name in ipairs({"main","testing/public-alpha","testing/legacy-compatibility"}) do
    local selected, endpoint=selectChannel(name)
    assert(selected==name and endpoint:sub(-#name:gsub("/","%%2F"))==name:gsub("/","%%2F"))
end
local runtimeBranch,_,runtimeOnly=selectChannel("runtime")
assert(runtimeBranch==default and runtimeOnly==true)
assert(not pcall(selectChannel,"unrecognized"),"unknown channel accepted")

local originalDofile=dofile
local selected
fs={exists=function(path) return path=="/helios/config.lua" end}
dofile=function(path)
    if path=="/helios/config.lua" then return {role="mainframe",releaseBranch=selected} end
    return originalDofile(path)
end
local config=originalDofile("src/core/config.lua")
for _,name in ipairs({"main","testing/public-alpha","testing/legacy-compatibility"}) do
    selected=name
    assert(config.load().releaseBranch==name,"channel not preserved: "..name)
end
selected=nil;assert(config.load().releaseBranch=="testing/public-alpha")
selected="unrecognized";assert(config.load().releaseBranch=="testing/public-alpha")
print("Release channel selection, revision endpoint, and configuration migration passed: "..default)
