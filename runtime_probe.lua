-- Standalone, read-only HELIOS runtime diagnostic. Generated; do not edit.
local runtime = (function()
-- HELIOS Runtime Contract 1: capability detection and portable providers.
-- This file is embedded verbatim in the bootstrap and installed with every role.
local compat = { contractVersion = 1, version = '1.0.0-alpha.3' }
local null = {}
compat.null = null

function compat.decodeJSON(source)
    local native = textutils and (textutils.unserializeJSON or textutils.unserialiseJSON)
    if type(native) == "function" then return native(source) end
    if type(source) ~= "string" then error("JSON must be a string", 2) end
    local i, length = 1, #source
    local function fail(message) error("Invalid JSON at byte " .. i .. ": " .. message, 0) end
    local function space()
        while i <= length and source:sub(i,i):match("[ \t\r\n]") do i = i + 1 end
    end
    local function unicode(code)
        if code <= 0x7f then return string.char(code) end
        if code <= 0x7ff then return string.char(0xc0 + math.floor(code/64), 0x80 + code%64) end
        if code <= 0xffff then
            return string.char(0xe0 + math.floor(code/4096), 0x80 + math.floor(code/64)%64, 0x80 + code%64)
        end
        return string.char(0xf0 + math.floor(code/262144), 0x80 + math.floor(code/4096)%64,
            0x80 + math.floor(code/64)%64, 0x80 + code%64)
    end
    local escape = { ['"']='"', ['\\']='\\', ['/']='/', b='\b', f='\f', n='\n', r='\r', t='\t' }
    local function hex()
        local digits = source:sub(i,i+3)
        if #digits ~= 4 or not digits:match("^%x%x%x%x$") then fail("bad Unicode escape") end
        i = i + 4
        return tonumber(digits,16)
    end
    local function stringValue()
        local out = {}
        i = i + 1
        while i <= length do
            local c = source:sub(i,i); i = i + 1
            if c == '"' then return table.concat(out) end
            if c == '\\' then
                local e = source:sub(i,i); i = i + 1
                if e == "u" then
                    local code = hex()
                    if code >= 0xd800 and code <= 0xdbff then
                        if source:sub(i,i+1) ~= "\\u" then fail("missing low surrogate") end
                        i = i + 2
                        local low = hex()
                        if low < 0xdc00 or low > 0xdfff then fail("invalid low surrogate") end
                        code = 0x10000 + (code-0xd800)*1024 + low-0xdc00
                    elseif code >= 0xdc00 and code <= 0xdfff then fail("unexpected low surrogate") end
                    out[#out+1] = unicode(code)
                elseif escape[e] then out[#out+1] = escape[e]
                else fail("invalid escape") end
            elseif string.byte(c) < 32 then fail("unescaped control character")
            else out[#out+1] = c end
        end
        fail("unterminated string")
    end
    local function numberValue()
        local start = i
        local function digit() return source:sub(i,i):match("%d") ~= nil end
        if source:sub(i,i) == "-" then i = i + 1 end
        if source:sub(i,i) == "0" then
            i = i + 1
            if digit() then fail("leading zero") end
        else
            if not digit() then fail("expected number") end
            repeat i = i + 1 until not digit()
        end
        if source:sub(i,i) == "." then
            i = i + 1
            if not digit() then fail("expected fractional digit") end
            repeat i = i + 1 until not digit()
        end
        if source:sub(i,i):match("[eE]") then
            i = i + 1
            if source:sub(i,i):match("[+-]") then i = i + 1 end
            if not digit() then fail("expected exponent digit") end
            repeat i = i + 1 until not digit()
        end
        local n = tonumber(source:sub(start,i-1))
        if n == nil or n ~= n or n == math.huge or n == -math.huge then fail("number out of range") end
        return n
    end
    local value
    value = function(depth)
        if depth > 128 then fail("nesting limit exceeded") end
        space()
        local c = source:sub(i,i)
        if c == '"' then return stringValue() end
        if c == "{" or c == "[" then
            local object = c == "{"
            local close = object and "}" or "]"
            local out = {}
            i = i + 1; space()
            if source:sub(i,i) == close then i = i + 1; return out end
            while true do
                local key = #out + 1
                if object then
                    if source:sub(i,i) ~= '"' then fail("expected object key") end
                    key = stringValue(); space()
                    if out[key] ~= nil then fail("duplicate object key") end
                    if source:sub(i,i) ~= ":" then fail("expected colon") end
                    i = i + 1
                end
                out[key] = value(depth+1); space()
                local nextChar = source:sub(i,i); i = i + 1
                if nextChar == close then return out end
                if nextChar ~= "," then fail("expected comma or " .. close) end
                space()
            end
        end
        for _, literal in ipairs({"true","false","null"}) do
            if source:sub(i,i+#literal-1) == literal then
                i = i + #literal
                if literal == "true" then return true end
                if literal == "false" then return false end
                return null
            end
        end
        if c == "-" or c:match("%d") then return numberValue() end
        fail("expected value")
    end
    local result = value(0); space()
    if i <= length then fail("trailing content") end
    return result
end

function compat.hasType(name, wanted)
    if type(peripheral.hasType) == "function" then return peripheral.hasType(name, wanted) end
    for _, kind in ipairs({peripheral.getType(name)}) do
        if kind == wanted then return true end
    end
    return false
end

-- Some legacy LuaJ builds invalidate next() when the current hash key is
-- removed inside pairs(). Collect keys first; mutate only after traversal.
function compat.prune(values, predicate, onRemove)
    local expired = {}
    for key, value in pairs(values) do
        if predicate(key, value) then expired[#expired + 1] = key end
    end
    for _, key in ipairs(expired) do
        values[key] = nil
        if onRemove then onRemove(key) end
    end
    return #expired
end

-- A Lua 5.1 global unpack is equivalent to table.unpack for our callers.
function compat.unpack(values, first, last)
    local provider = (table and table.unpack) or unpack
    if type(provider) ~= "function" then error("No supported unpack provider", 2) end
    return provider(values, first or 1, last or #values)
end

local function callable(api, key)
    return type(api) == "table" and type(api[key]) == "function"
end
local function all(api, keys)
    for _, key in ipairs(keys) do if not callable(api, key) then return false end end
    return true
end
-- HELIOS uses these five unsigned 32-bit operations. Avoid signed Java
-- conversion and large floating-point products: every intermediate is exact.
local U32 = 4294967296
local function uint(value)
    return math.floor(value) % U32
end
local function signed(value)
    local n = uint(value)
    return n >= 2147483648 and n - U32 or n
end

local function portableBitwise()
    local masks = {}
    for a = 0,15 do
        for b = 0,15 do
            local x,y,result,place = a,b,0,1
            for _ = 1,4 do
                if x % 2 == 1 and y % 2 == 1 then result = result + place end
                x,y,place = math.floor(x/2),math.floor(y/2),place*2
            end
            masks[a*16+b] = result
        end
    end
    local function binary(a,b,xor)
        a,b = uint(a),uint(b)
        if not xor and b == U32-1 then return a end
        local result,place = 0,1
        for _=1,8 do
            local x,y = a%16,b%16
            local both = masks[x*16+y]
            result = result + (xor and (x+y-2*both) or both)*place
            a,b,place = math.floor(a/16),math.floor(b/16),place*16
        end
        return result
    end
    local ops = {}
    ops.band = function(a,b) return binary(a,b,false) end
    ops.bxor = function(a,b) return binary(a,b,true) end
    function ops.lshift(a,n)
        n = math.floor(n)
        if n < 0 then return ops.rshift(a,-n) end
        if n >= 32 then return 0 end
        return (uint(a) % 2^(32-n)) * 2^n
    end
    function ops.rshift(a,n)
        n = math.floor(n)
        if n < 0 then return ops.lshift(a,-n) end
        if n >= 32 then return 0 end
        return math.floor(uint(a) / 2^n)
    end
    function ops.rrotate(a,n)
        n = math.floor(n)%32
        if n == 0 then return uint(a) end
        return ops.rshift(a,n) + ops.lshift(a,32-n)
    end
    return ops
end

local function bitwiseSelfTest(ops)
    if not all(ops,{"bxor","band","lshift","rshift","rrotate"}) then return false end
    local ok,match = pcall(function()
        return ops.bxor(0xf0f0f0f0,0x0ff00ff0)==0xff00ff00
            and ops.bxor(0xffffffff,0)==0xffffffff
            and ops.band(5*U32+123,0xffffffff)==123
            and ops.band(0xfafafafa,0x0f0f0f0f)==0x0a0a0a0a
            and ops.lshift(0xffffffff,24)==0xff000000
            and ops.lshift(1,32)==0
            and ops.rshift(0x80000000,31)==1
            and ops.rshift(0xffffffff,32)==0
            and ops.rrotate(0x89abcdef,8)==0xef89abcd
            and ops.rrotate(0x80000001,0)==0x80000001
    end)
    return ok and match==true
end

-- Prefer complete, proven native APIs. For old CraftOS, reuse its fast
-- two-argument Java bit operations with signed inputs and unsigned outputs.
-- A portable implementation also works on hosts without any bit API.
function compat.selectBitwise(native, legacy)
    if bitwiseSelfTest(native) then return native,"native","host bit32" end
    local ops = portableBitwise()
    local accelerated = false
    for _, name in ipairs({"band","bxor"}) do
        local expected = ops[name]
        for _, api in ipairs({native or {},legacy or {}}) do
            if callable(api,name) then
                local fn = api[name]
                local wrapped = function(a,b) return uint(fn(signed(a),signed(b))) end
                local ok,match = pcall(function()
                    for _, pair in ipairs({{0xffffffff,0x80000001},{0xf0f0f0f0,0x0ff00ff0},
                        {5*U32+123,0xffffffff},{0,0},{0x80000000,0xffffffff}}) do
                        if wrapped(pair[1],pair[2]) ~= expected(pair[1],pair[2]) then return false end
                    end
                    return true
                end)
                if ok and match then ops[name]=wrapped; accelerated=true; break end
            end
        end
    end
    if bitwiseSelfTest(ops) then
        return ops,"bundled",accelerated and "host-assisted" or "portable Lua"
    end
    return nil,"missing","self-test failed"
end

function compat.getBitwise()
    local ops,provider,detail = compat.selectBitwise(bit32,bit)
    if not ops then error("HELIOS bitwise provider self-test failed",2) end
    return ops,provider,detail
end

-- Some LuaJ formatters coerce large numbers to signed Java ints.
-- Two unsigned 16-bit fields preserve the exact existing wire format.
function compat.hex32(value)
    local n=uint(value)
    return string.format("%04x%04x",math.floor(n/65536),n%65536)
end

local function safeCall(fn)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn)
    if ok then return value end
    return nil
end

-- No hardware writes, HTTP requests, configuration changes, or global shims.
-- The injected environment is only for detector tests, never for provisioning.
function compat.inspect(env, phase, context)
    env = env or {
        luaVersion = _VERSION, host = _HOST, os = os, table = table,
        unpack = unpack, textutils = textutils, peripheral = peripheral,
        term = term, fs = fs, http = http, bit32 = bit32, bit = bit,
        -- Legacy dofile loads into _G, not the shell program's environment.
        shell = (context and context.shell) or shell,
        rednet = rednet, colors = colors, keys = keys, parallel = parallel,
    }
    phase = phase or "runtime"
    local bootstrap = phase == "bootstrap"
    local report = {
        contractVersion = compat.contractVersion, version = compat.version,
        phase = phase, lua = tostring(env.luaVersion or "unknown"),
        host = tostring(env.host or "unknown"),
        craftOS = tostring(safeCall(env.os and env.os.version) or "unknown"),
        capabilities = {}, missing = {}, provisions = {}, ready = true,
    }
    local nativeTerm = safeCall(env.term and env.term.current) or env.term
    local legacy = false
    local function add(id, label, provider, required, note)
        local item = { id=id, label=label, provider=provider, required=required==true, note=note }
        report.capabilities[#report.capabilities+1] = item
        if provider == "bundled" then
            legacy = true; report.provisions[#report.provisions+1] = id
        elseif provider == "missing" and required then
            report.ready = false; report.missing[#report.missing+1] = id
        end
    end
    add("json","JSON decoder",
        (callable(env.textutils,"unserializeJSON") or callable(env.textutils,"unserialiseJSON")) and "native" or "bundled",
        true,"runtime.decodeJSON")
    local hasType = callable(env.peripheral,"hasType")
    add("peripheral_type","Peripheral type matching",
        hasType and "native" or (callable(env.peripheral,"getType") and "bundled" or "missing"),
        true,"runtime.hasType")
    add("unpack","Table unpack",
        callable(env.table,"unpack") and "native" or (type(env.unpack)=="function" and "bundled" or "missing"),
        not bootstrap,"runtime.unpack")
    add("cursor_blink","Cursor blink readback",
        callable(nativeTerm,"getCursorBlink") and "native" or
            (callable(nativeTerm,"setCursorBlink") and "bundled" or "missing"),
        false,"display tracks blink state when getter is absent")
    add("palette","Custom terminal palette",callable(nativeTerm,"setPaletteColor") and "native" or "missing",
        false,"default terminal colors remain usable")
    add("utc_clock","UTC epoch clock",callable(env.os,"epoch") and "native" or "missing",
        not bootstrap,"required for facility timestamps; no fake clock")
    local _, bitProvider, bitDetail = compat.selectBitwise(env.bit32, env.bit)
    add("bitwise","32-bit bitwise operators", bitProvider,
        not bootstrap,bitDetail)
    report.bitwiseImplementation = bitDetail
    add("events","Event loop and timers",
        all(env.os,{"pullEvent","pullEventRaw","queueEvent","startTimer"}) and "native" or "missing",true)
    add("computer_id","Computer identity",callable(env.os,"getComputerID") and "native" or "missing",true)
    add("filesystem","Filesystem operations",
        all(env.fs,{"open","exists","isDir","list","makeDir","delete","move","copy","combine","getDir","getFreeSpace"}) and "native" or "missing",true)
    add("serialization","Lua configuration serialization",
        all(env.textutils,{"serialize","unserialize"}) and "native" or "missing",true)
    add("peripherals","Peripheral discovery and calls",
        all(env.peripheral,{"getNames","getType","getMethods","wrap","call","isPresent"}) and "native" or "missing",true)
    add("terminal","Terminal drawing",
        all(nativeTerm,{"write","clear","clearLine","getSize","getCursorPos","setCursorPos","setCursorBlink","setBackgroundColor","getBackgroundColor","setTextColor","getTextColor","isColor","scroll","blit"}) and "native" or "missing",
        true)
    add("terminal_redirect","Terminal redirect",
        all(env.term,{"current","redirect"}) and "native" or "missing",not bootstrap)
    add("rednet","Rednet API",
        all(env.rednet,{"open","close","isOpen","send","broadcast"}) and "native" or "missing",not bootstrap)
    add("shell","Shell execution",
        callable(env.shell,"run") and "native" or "missing",bootstrap,
        "shell.run is needed by the installer, not by the operating core")
    add("http","HTTP download API",callable(env.http,"get") and "native" or "missing",bootstrap,
        "binary transfer support is verified by package sizes during actual downloads")
    add("table_cleanup","Safe collection cleanup","portable",true,"runtime.prune")
    report.profile = not report.ready and "BLOCKED" or (legacy and "LEGACY" or "NATIVE")
    return report
end

function compat.printReport(report, emit)
    local print = emit or print
    print("HELIOS Runtime: " .. report.version .. " (contract " .. report.contractVersion .. ")")
    print("Host: " .. report.host)
    print("CraftOS: " .. report.craftOS .. " / " .. report.lua)
    print("Profile: " .. report.profile .. " / " .. report.phase)
    print("Required capabilities: " .. (report.ready and "PASS" or "MISSING"))
    print("Bundled providers: " .. (#report.provisions > 0 and table.concat(report.provisions, ", ") or "none"))
    for _, item in ipairs(report.capabilities) do
        print(item.label .. ": " .. string.upper(item.provider) ..
            (item.provider == "missing" and (item.required and " (required)" or " (optional)") or ""))
    end
    print("Bitwise check: " .. report.bitwiseImplementation)
    print(report.ready and "Runtime capability checks passed." or
        ("Missing requirements: " .. table.concat(report.missing,", ")))
end

function compat.showReport(report)
    local lines = {}
    compat.printReport(report, function(line) lines[#lines+1] = line end)
    if textutils and type(textutils.pagedPrint) == "function" then
        textutils.pagedPrint(table.concat(lines, "\n"))
    else
        for _, line in ipairs(lines) do print(line) end
    end
end

function compat.requireReady(report)
    if not report.ready then
        error("Unsupported HELIOS " .. report.phase .. " environment: missing " ..
            table.concat(report.missing,", ") .. ". Run the runtime diagnostic for details.", 0)
    end
    return report
end

return compat
end)()
local phase = (...) == "bootstrap" and "bootstrap" or "runtime"
runtime.showReport(runtime.inspect(nil, phase))
