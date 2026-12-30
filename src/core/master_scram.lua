-- Plant-wide operator SCRAM. Independent of maintenance and Guardian emergency commands.
local scram = {}
local ROOT = "/helios/data/master-scram"
local function encode(value)
    return (value:gsub(".", function(c) return ("%02x"):format(c:byte()) end))
end
local function decode(value)
    if not value:match("^%x+$") or #value % 2 ~= 0 then return nil end
    return (value:gsub("(%x%x)", function(c) return string.char(tonumber(c,16)) end))
end

function scram.new()
    local s = { phase="normal", targets={}, results={}, nextSend={}, guardianSentAt={}, silenced=false }
    if fs.exists(ROOT) then
        s.phase="latched"
        local ok, entries=pcall(fs.list,ROOT)
        if not ok then s.persistenceFault=true; return s end
        for _, entry in ipairs(entries) do
            if entry ~= "ready" then
                local key=decode(entry)
                if key then s.targets[key]=true else s.persistenceFault=true end
            end
        end
        if not fs.exists(ROOT.."/ready") then s.persistenceFault=true end
    end
    return s
end

function scram.blocked(s) return s.phase=="latched" end
function scram.remaining(s, now)
    return math.max(0, math.ceil((s.deadline or now)-now))
end
function scram.arm(s, now)
    if s.phase~="normal" then return false end
    s.phase="armed"; s.armUntil=now+15
    return true
end
function scram.start(s, now)
    if s.phase~="armed" or now>=s.armUntil then return false end
    s.phase="pending"; s.deadline=now+5; s.silenced=false
    return true
end
function scram.abort(s, now)
    if s.phase=="armed" or (s.phase=="pending" and now<s.deadline) then
        s.phase="normal"; s.deadline=nil; return true
    end
    return false
end

-- A directory is the persistent latch. Each target is recorded before issuing
-- commands; an interrupted initialization stays latched and unconfirmed.
function scram.remember(s, kind, name)
    local key=kind..":"..name
    if s.targets[key] then return key end
    s.targets[key]=true
    local ok=pcall(fs.makeDir, ROOT.."/"..encode(key))
    if not ok or not fs.exists(ROOT.."/"..encode(key)) then
        s.persistenceFault=true
        pcall(fs.delete,ROOT.."/ready")
    end
    return key
end
function scram.advance(s, now, enumerate)
    if s.phase=="armed" and now>=s.armUntil then s.phase="normal"; return "disarmed" end
    if s.phase~="pending" or now<s.deadline then return nil end
    s.phase="latched"; s.silenced=false; s.results={}
    local ok=pcall(fs.makeDir,ROOT)
    if not ok or not fs.exists(ROOT) then s.persistenceFault=true end
    enumerate(function(kind,name) scram.remember(s,kind,name) end)
    if not s.persistenceFault then
        local ready=pcall(fs.makeDir,ROOT.."/ready")
        if not ready or not fs.exists(ROOT.."/ready") then s.persistenceFault=true end
    end
    return "latched"
end

-- These only use the existing hardware-adapter contracts. No storage, gate
-- or arbitrary peripheral writes enter the master SCRAM path.
function scram.stopReactor(reactor, adapter, allowed)
    if not allowed then return false end
    if not reactor.error and reactor.active==false then return true end
    local ok, stopped=pcall(adapter.setActive,reactor,false)
    if ok and stopped==true then reactor.active=false;return true end
    return false
end
function scram.stopTurbine(turbine, adapter, allowed)
    if not allowed then return false end
    if not turbine.error and turbine.active==false and tonumber(turbine.flowRateMax)==0 then return true end
    local flowOk, flow=pcall(adapter.setFlowLimit,turbine,0)
    local stopOk, stopped=pcall(adapter.setActive,turbine,false)
    if flowOk and flow==true then turbine.flowRateMax=0 end
    if stopOk and stopped==true then turbine.active=false end
    return flowOk and flow==true and stopOk and stopped==true
end
function scram.checkGuardian(facility, sentAt, now, window, allowed)
    if not allowed or not sentAt or not facility.scramTelemetryAt or
       facility.scramTelemetryAt<=sentAt or now-facility.scramTelemetryAt>window or
       now-(tonumber(facility.lastSeen) or 0)>window then return false,false end
    local telemetry=facility.telemetry or {}
    if telemetry.telemetryStale==true then return false,false end
    local stopped=(telemetry.state=="offline" or telemetry.state=="cold") and
        telemetry.request=="OFF" and telemetry.scramPersisted==true and (tonumber(telemetry.remoteTarget) or 0)==0
    local cooling=telemetry.state=="cooling" or telemetry.state=="stopping"
    return stopped,cooling
end
function scram.beginPoll(s) s.results={} end
function scram.result(s, kind, name, verified, detail)
    local key=scram.remember(s,kind,name)
    s.results[key]={verified=verified==true,detail=detail}
end
function scram.summary(s, now)
    local total, verified, pending=0,0,0
    for key in pairs(s.targets) do
        total=total+1
        if s.results[key] and s.results[key].verified then verified=verified+1
        elseif s.results[key] and s.results[key].detail=="progress" then pending=pending+1 end
    end
    local status=s.phase
    if status=="latched" then
        status=(not s.persistenceFault and s.polled and verified==total) and "complete" or "incomplete"
        if not s.persistenceFault and (not s.polled or (pending>0 and verified+pending==total)) then status="progress" end
    end
    return { phase=s.phase,status=status,seconds=scram.remaining(s,now),
        total=total,verified=verified,persistenceFault=s.persistenceFault==true,
        resetArmed=s.resetUntil~=nil and now<s.resetUntil,silenced=s.silenced }
end
function scram.armReset(s,now)
    if s.phase~="latched" or scram.summary(s,now).status~="complete" then return false end
    s.resetUntil=now+15; return true
end
function scram.resume(s,now)
    if not s.resetUntil or now>=s.resetUntil or scram.summary(s,now).status~="complete" then return false end
    local ok=pcall(fs.delete,ROOT)
    if not ok or fs.exists(ROOT) then s.persistenceFault=true;return false end
    s.phase="normal";s.resetUntil=nil;s.targets={};s.results={};s.nextSend={};s.guardianSentAt={};s.polled=false
    s.lastResult=nil;s.lastSound=nil;s.lastSecond=nil;s.silenced=false
    return true
end

-- Common presentation, independent of renderer, with explicit text and
-- alternating colour during the abort window. No remote control buttons.
function scram.banner(gui, language, info)
    if not info or info.phase=="normal" then return end
    local width=select(1,term.getSize())
    local colour=info.status=="armed" and colors.orange or colors.red
    if info.status=="pending" and info.seconds%2==0 then colour=colors.orange end
    local label=language.get("scram."..(info.persistenceFault and "storage_fault" or info.status),{seconds=info.seconds,
        verified=info.verified,total=info.total})
    gui.text(1,2,label,colors.black,colour,width)
end
function scram.toolbar(gui,language,info,allowed)
    local width=select(1,term.getSize())
    local buttons={}
    local function button(action,key,right,colour)
        local label=language.fit("scram."..key,math.max(1,math.floor(width/2)-3))
        buttons[action]=gui.button(right and math.max(1,width-gui.length(label)-1) or 1,3,
            label,colors.white,colour)
    end
    if info.phase=="normal" then
        if allowed then button("arm","arm",false,colors.gray) end
    elseif info.phase=="armed" then
        button("abort","cancel",false,colors.gray)
        if allowed then button("start","start",true,colors.red) end
    elseif info.phase=="pending" then
        button("abort","abort",false,colors.red)
    elseif info.phase=="latched" then
        if info.resetArmed and allowed and info.status=="complete" then
            button("resume","resume",false,colors.orange)
            button("silence","silence",true,colors.gray)
        else
            button("silence","silence",false,colors.gray)
            if allowed and info.status=="complete" then button("reset","reset",true,colors.gray) end
        end
    end
    return buttons
end
return scram
