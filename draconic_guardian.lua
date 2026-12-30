-- HELIOS Draconic Guardian v1.2.0-alpha.51g
-- Dedicated local Draconic controller. Never install this on the normal
-- HELIOS modem bus: it owns exactly one reactor component and its two gates.

local FIELD_TARGET, FIELD_EMERGENCY = 50, 15
local MAX_TEMPERATURE, MINIMUM_FUEL = 8000, 5
local REFUEL_OFFER_FUEL, REFUEL_VERIFY_FUEL = 5, 5
-- Draconic's peripheral telemetry reports live generation but not a safe
-- maximum output. Establish one by proving progressively larger exports.
-- The calibration may approach the real limit, but never crosses the 15%
-- hard shutdown interlock: 17% is the operating-edge cutoff.
local COMMISSION_START_FLOW, COMMISSION_SAMPLES = 50000, 20
local COMMISSION_FIELD_FLOOR, COMMISSION_TEMP_LIMIT = 17, 7500
local COMMISSION_STEP_RATIO, COMMISSION_MIN_STEP = 1.25, 50000
local COMMISSION_SHORTFALL_SAMPLES = 20
local COMMISSION_FIELD_TARGET, COMMISSION_FIELD_TUNE_SAMPLES = 45, 10
-- A cool reactor ramps up to a new export request over several seconds.  This
-- is a settling period, not evidence that the output path has reached its
-- ceiling, so do not score it as a failed sample.
local COMMISSION_SETTLE_SAMPLES = 120
local FRACTION = { OFF = 0, MIN = .25, MED = .50, MAX = 1 }
local PRESET_RAMP_STEP = 50000
-- Draconic generation efficiency changes across a fuel cycle.  MAX therefore
-- proves a fresh ceiling in 5% conversion bands instead of treating the
-- initial commissioning result as a permanent limit.  A trial must remain
-- healthy for 30 seconds before it is remembered, and containment degradation
-- immediately rolls it back to the last proven value.
local LIFECYCLE_BAND, LIFECYCLE_PROOF_SAMPLES = 5, 120
local LIFECYCLE_SAMPLE_INTERVAL, LIFECYCLE_PROBE_INTERVAL = 1, 15*60
local LIFECYCLE_FIELD_FLOOR, LIFECYCLE_PROBE_FIELD = 30, 35
local LIFECYCLE_TEMP_LIMIT, LIFECYCLE_PROBE_TEMP, LIFECYCLE_ROLLBACK_TEMP = 7500, 7800, 8100
local LIFECYCLE_LEEWAY_FIELD, LIFECYCLE_FIELD_DRIFT = 40, .5
local LIFECYCLE_STEP_RATIO, LIFECYCLE_MIN_STEP = 1.02, 50000
local FIELD_TUNE_SAMPLES, FIELD_TUNE_RATIO = 150, .02
local FIELD_RECOVERY_RATIO, MINIMUM_FIELD_INPUT = .05, 50000
local SAFE_INJECTOR_BASELINE = 1900000
-- Automatic shutdown voting rejects isolated telemetry spikes. Each dynamic
-- signal must persist before it becomes a vote; three concurrent independent
-- votes initiate a controlled shutdown. Unrestricted control remains warning
-- only, as explicitly selected by the operator.
local SAFETY_VOTES_REQUIRED = 3
local SAFETY_TREND_SAMPLES, SAFETY_DEFICIT_SAMPLES = 12, 8
local SAFETY_LOW_FIELD, SAFETY_HIGH_TEMP = 35, 7750
-- During a controlled shutdown the containment drain falls with the core.
-- Follow that drain instead of pinning the injector at its learned ceiling.
-- A weakening field always wins over efficiency and restores full input.
local SHUTDOWN_FIELD_EMERGENCY, SHUTDOWN_FIELD_TARGET = 50, 90
local MANUAL_GATE_FINE_STEP, MANUAL_GATE_SMALL_STEP = 1000, 10000
local MANUAL_GATE_STEP, MANUAL_GATE_LARGE_STEP = 100000, 1000000
local GUARDIAN_VERSION = "1.2.0-alpha.51g"
local EFFICIENCY_THERMAL_STRIKES, EFFICIENCY_THERMAL_COOLDOWN = 3, 15*60
local EFFICIENCY_THERMAL_TOLERANCES = {.25,.5,1,2}
local PROFILER_REQUEST_CHANNEL, PROFILER_TELEMETRY_CHANNEL = 43120, 43121
local SETTINGS = fs.exists("/helios") and "/helios/data/draconic_guardian.lua" or
  ".helios-draconic-guardian.lua"
local SETTINGS_PENDING,SETTINGS_BACKUP=SETTINGS..".new",SETTINGS..".bak"
local language,guardianConfig,accessibility
if fs.exists("/helios/core/i18n.lua") and fs.exists("/helios/config.lua") then
  local okConfig,loadedConfig=pcall(dofile,"/helios/config.lua");if okConfig then guardianConfig=loadedConfig end
  local ok,service=pcall(function() return dofile("/helios/core/i18n.lua").new(guardianConfig) end)
  if ok then language=service end
  local okAccess,loadedAccess=pcall(dofile,"/helios/core/accessibility.lua")
  if okAccess then accessibility=loadedAccess;accessibility.apply(term.current(),guardianConfig) end
end
local function tr(key,values,fallback) return language and language.get(key,values,fallback) or fallback end
local guardianLog
if fs.exists("/helios/core/event_log.lua") then
  local ok,loaded=pcall(dofile,"/helios/core/event_log.lua");if ok then guardianLog=loaded end
end
local function guardianRecord(key,severity,values,pages)
  if not guardianLog or (guardianConfig and guardianConfig.logging and guardianConfig.logging.enabled==false) then return end
  pcall(guardianLog.append,key,{severity=severity,subsystem="guardian",values=values,pages=pages,
    retentionDays=guardianConfig and guardianConfig.logging and guardianConfig.logging.retentionDays or 7})
end
local facilityNetwork,facilityProtocol,facilityIdentity,facilitySequence,facilityTracker
local facilityConnected,facilityLastWelcome=false,nil
local facilityCollectorId,facilityCollectorRole,facilityCollectorPriority=nil,nil,-1
local facilityCollectorLeaseUntil=0
local facilitySiteId="default"
if fs.exists("/helios/config.lua") then
  local okConfig=type(guardianConfig)=="table"
  if okConfig and type(guardianConfig)=="table" and type(guardianConfig.network)=="table" and
     type(guardianConfig.network.siteId)=="string" and guardianConfig.network.siteId~="" then
    facilitySiteId=guardianConfig.network.siteId
  end
end
if fs.exists("/helios/core/network.lua") and fs.exists("/helios/core/facility_protocol.lua") then
  local okNetwork,loadedNetwork=pcall(dofile,"/helios/core/network.lua")
  local okProtocol,loadedProtocol=pcall(dofile,"/helios/core/facility_protocol.lua")
  if okNetwork and okProtocol then
    facilityNetwork,facilityProtocol=loadedNetwork,loadedProtocol
    facilityNetwork.configure(guardianConfig)
    facilityNetwork.openAll()
    facilityIdentity=facilityProtocol.identity({
      nodeId="guardian:draconic-"..tostring(os.getComputerID()),
      sessionId=facilityNetwork.sessionId("guardian"),role="guardian",
      software="draconic_guardian",softwareVersion=GUARDIAN_VERSION,
    })
    facilitySequence=0;facilityTracker=facilityProtocol.newSequenceTracker()
  end
end

local function hasType(name, fragment)
  for _, t in ipairs({ peripheral.getType(name) }) do
    if string.find(string.lower(tostring(t or "")), fragment, 1, true) then return true end
  end
  return false
end
local function sort(t) table.sort(t, function(a,b) return tostring(a) < tostring(b) end); return t end
local function localSides() local r = {}; for _, s in ipairs(rs.getSides()) do if peripheral.isPresent(s) then r[s] = true end end; return r end
local function inspect()
  local p, localReactors, remoteReactors, directGates, exportGates, modems, remoteMonitors = localSides(), {}, {}, {}, {}, {}, {}
  for side in pairs(p) do
    if hasType(side, "draconic_reactor") then localReactors[#localReactors+1] = side end
    if hasType(side, "flow_gate") then
      directGates[#directGates+1] = side
      -- Fixed Guardian topology: one local Flux Gate on LEFT or RIGHT is the
      -- reactor's export throttle. It never provides containment power.
      if side == "left" or side == "right" then exportGates[#exportGates+1] = side end
    end
    if hasType(side, "modem") then modems[#modems+1] = side end
  end
  local inputs = {}; for _, n in ipairs(peripheral.getNames()) do
    if not p[n] then
      if hasType(n,"draconic_reactor") then remoteReactors[#remoteReactors+1]=n end
      if hasType(n,"flow_gate") then inputs[#inputs+1]=n end
      if hasType(n,"monitor") then remoteMonitors[#remoteMonitors+1]=n end
    end
  end
  local reactors={};for _,n in ipairs(localReactors) do reactors[#reactors+1]=n end;for _,n in ipairs(remoteReactors) do reactors[#reactors+1]=n end
  sort(reactors);sort(directGates);sort(exportGates);sort(modems);sort(remoteMonitors);sort(inputs)
  local why={}; if #reactors~=1 then why[#why+1]="Require exactly one reactor component (direct or wired)" end
  if #exportGates~=1 then why[#why+1]="Require exactly one local export gate on LEFT or RIGHT (never both)" end
  if #directGates~=#exportGates then why[#why+1]="No other Flux Gate may be directly attached to the Guardian" end
  if #modems<1 then why[#why+1]="Require one local wired modem/peripheral hub" end
  -- The sole remote gate reachable through the wired modem is always the
  -- injector-feed gate. Guardian uses it only to sustain field strength.
  if #inputs~=1 then why[#why+1]="Require exactly one modem-connected injector field gate" end
  return {ready=#why==0,reasons=why,reactor=reactors[1],output=exportGates[1],modem=modems[1],
    monitor=#remoteMonitors==1 and remoteMonitors[1] or nil,monitorCount=#remoteMonitors,input=inputs[1]}
end
local function call(n,m,...)
  if not n then return nil,"missing" end
  local ok,v=pcall(peripheral.call,n,m,...); if not ok then return nil,tostring(v) end; return v
end
local gateApplied,gateCommands,gateTargets={},{},{}
local function read(b)
  if type(b)~="table" or not b.reactor or not b.input or not b.output then
    return nil,"required reactor or flow gate is unavailable"
  end
  local r,e=call(b.reactor,"getReactorInfo"); if type(r)~="table" then return nil,e or "getReactorInfo failed" end
  local inputSet=call(b.input,"getFlowOverride");if inputSet==nil then inputSet=call(b.input,"getSignalLowFlow") end
  local outputSet=call(b.output,"getFlowOverride");if outputSet==nil then outputSet=call(b.output,"getSignalLowFlow") end
  if tonumber(inputSet) then gateApplied[b.input]=tonumber(inputSet) end
  if tonumber(outputSet) then gateApplied[b.output]=tonumber(outputSet) end
  return {reactor=r,inputFlow=call(b.input,"getFlow"),outputFlow=call(b.output,"getFlow"),inputSet=inputSet,outputSet=outputSet,inputOverride=call(b.input,"getOverrideEnabled"),outputOverride=call(b.output,"getOverrideEnabled")}
end
local function gate(n,v,force)
  -- Peripheral detach events can arrive while the control worker is between
  -- telemetry and its next gate write. Treat a missing/replaced gate as a
  -- recoverable hardware interruption instead of indexing the command cache
  -- with nil and terminating every Guardian worker.
  if not n then return false,"flow gate unavailable" end
  local flow=math.max(0,math.floor(tonumber(v) or 0))
  gateTargets[n]=flow
  local applied=tonumber(gateApplied[n])
  if not force and applied and math.abs(applied-flow)<1 then return true end
  local previous=gateCommands[n]
  local now=os.clock()
  if not force and previous and previous.flow==flow and now-previous.sent<.75 then return true end
  local enabled,enableError=call(n,"setOverrideEnabled",true);if enabled==nil and enableError then return false,enableError end
  local _,flowError=call(n,"setFlowOverride",flow);if flowError then return false,flowError end
  gateCommands[n]={flow=flow,sent=now}
  return true
end
local function positive(v) v=tonumber(v);return v and v>0 and math.floor(v) or nil end
local function adoptInjectorBaseline(d,c)
  if not positive(c.injectorBaseline) then
    -- Prefer the configured gate limit over live flow: live flow drops when
    -- the reactor is cool, but the configured limit remains the proven field
    -- support capacity selected by the operator.
    c.injectorBaseline=positive(d.inputSet) or positive(d.inputFlow)
    if not positive(c.injectorBaseline) then
      local status=string.lower(tostring(d and d.reactor and d.reactor.status or "unknown"))
      if status=="cold" or status=="offline" then
        -- A replacement/factory-new gate legitimately has a zero setpoint.
        -- Seed it only while the reactor is fully stopped; inventing a field
        -- limit for a live core would hide a dangerous wiring fault.
        c.injectorBaseline=SAFE_INJECTOR_BASELINE
      end
    end
  end
  return positive(c.injectorBaseline)
end
local function acquireGates(b,d,c)
  local injectorCap=adoptInjectorBaseline(d,c)
  if not injectorCap then
    c.gatesOwned=false;c.gateError="no positive injector gate limit to adopt"
    c.message="CONTROL LOCKED: set the injector gate manually, then restart Guardian"
    return false
  end
  if not positive(d.inputSet) then
    -- Best-effort physical fallback as well as direct computer control. Both
    -- redstone states sustain containment if the computer later reboots.
    call(b.input,"setSignalLowFlow",injectorCap)
    call(b.input,"setSignalHighFlow",injectorCap)
  end
  if c.inputControlVerified==true and c.outputControlVerified==true then c.gatesOwned=true;c.gateError=nil;return true end
  if d.inputOverride==true and d.outputOverride==true and
     tonumber(d.inputSet) and math.abs(tonumber(d.inputSet)-injectorCap)<1 and
     tonumber(d.outputSet) and math.abs(tonumber(d.outputSet))<1 then
    c.gatesOwned=true;c.inputControlVerified=true;c.outputControlVerified=true;c.gateError=nil;return true
  end
  -- Containment first, then export. Never close field support while taking control.
  local inputOk,inputError=gate(b.input,injectorCap,true)
  local outputOk,outputError=gate(b.output,0,true)
  local inputReported=call(b.input,"getOverrideEnabled")==true
  local outputReported=call(b.output,"getOverrideEnabled")==true
  local inputSet=call(b.input,"getFlowOverride");if inputSet==nil then inputSet=call(b.input,"getSignalLowFlow") end
  local outputSet=call(b.output,"getFlowOverride");if outputSet==nil then outputSet=call(b.output,"getSignalLowFlow") end
  -- Some DE builds show "Overridden" in the GUI but return false/nil from
  -- getOverrideEnabled(). A successful command whose override setpoint reads
  -- back exactly is equivalent proof that this computer owns the gate.
  local inputOwned=inputReported or (inputOk and tonumber(inputSet) and math.abs(tonumber(inputSet)-injectorCap)<1)
  local outputOwned=outputReported or (outputOk and tonumber(outputSet) and math.abs(tonumber(outputSet))<1)
  c.inputControlVerified=inputOwned==true;c.outputControlVerified=outputOwned==true
  c.gatesOwned=inputOk and outputOk and inputOwned and outputOwned
  if not c.gatesOwned then
    c.message="CONTROL LOCKED: gate override not acquired (field "..tostring(inputOwned)..", output "..tostring(outputOwned)..")"
    c.gateError=inputError or outputError
  else c.gateError=nil end
  return c.gatesOwned
end
local reactorCommands={}
local function reactor(n,m)
  local now=os.clock();local previous=reactorCommands[n]
  if previous and previous.method==m and now-previous.sent<.75 then return true end
  local ok,result=pcall(peripheral.call,n,m)
  if ok then reactorCommands[n]={method=m,sent=now} end
  return ok,result
end

local function chargeableStatus(status)
  status=string.lower(tostring(status or ""))
  return status=="offline" or status=="cold"
end

-- A requested export is only meaningful once the core is actually online.
-- Keep the entire charge -> activate sequence in one place so the manual
-- selector, commissioning, and the explicit activation control behave alike.
local function ensureStarted(b,c,status,reason,fieldTarget,telemetry)
  local fieldSupply=positive(fieldTarget) or positive(c.injectorBaseline) or 0
  local function percent(value,maximum)
    value,maximum=tonumber(value),tonumber(maximum)
    return value and maximum and maximum>0 and value/maximum*100 or nil
  end
  -- Remember that a complete charge -> activate sequence is in progress.
  -- Without this latch, a demand issued while STOPPING reaches CHARGING on the
  -- next tick and can remain there forever without sending activation.
  c.initialRequested=true
  gate(b.output,0)
  -- Some Flux Gate builds cannot report getFlowOverride(). Their redstone-low
  -- fallback can still read 1.9M after a shutdown left the real override at
  -- zero. Never trust that cached fallback while starting: reassert the actual
  -- containment override every startup pass.
  gate(b.input,fieldSupply,true)
  if status=="stopping" or status=="cooling" then
    c.startActivated=false
    c.message=reason..": waiting for controlled stop before charging"
    return true
  end
  -- Draconic Evolution exposes a fully stopped reactor as COLD in some
  -- versions and OFFLINE in others. Both are chargeable terminal states.
  if chargeableStatus(status) then
    reactor(b.reactor,"chargeReactor")
    c.startActivated=false
    c.message=reason..": charging containment"
    return true
  end
  if status=="charging" then
    c.startActivated=false
    c.message=reason..": charging reactor; waiting for CHARGED"
    return true
  end
  local field=percent(telemetry and telemetry.fieldStrength,
    telemetry and telemetry.maxFieldStrength)
  local saturation=percent(telemetry and telemetry.energySaturation,
    telemetry and telemetry.maxEnergySaturation)
  local temperature=tonumber(telemetry and telemetry.temperature)
  local warmReady=(status=="warming_up" or status=="warning_up") and
    field and field>=49.5 and saturation and saturation>=49.5 and
    temperature and temperature>=1990
  if status=="charged" or warmReady then
    if not c.startActivated then
      reactor(b.reactor,"activateReactor")
      c.startActivated=true
    end
    c.message=reason..": activation sent; waiting for ONLINE"
    return true
  end
  if status=="warming_up" or status=="warning_up" then
    c.startActivated=false
    c.message=string.format("%s: charging (core %.0f/2000 C, field %.1f%%, saturation %.1f%%)",
      reason,temperature or 0,field or 0,saturation or 0)
    return true
  end
  if status=="online" or status=="running" then
    c.initialRequested=false
    c.startActivated=false
    return false
  end
  c.message=reason..": waiting for reactor state "..string.upper(status)
  return true
end
local function pct(a,b) if tonumber(a) and tonumber(b) and tonumber(b)>0 then return tonumber(a)/tonumber(b)*100 end end
local meltdownTrend={risingTemperature=0,fallingField=0}
local function updateMeltdownTrend(r,trend)
  trend=trend or meltdownTrend
  local field=pct(r and r.fieldStrength,r and r.maxFieldStrength)
  local temperature=tonumber(r and r.temperature)
  trend.risingTemperature=temperature and trend.temperature and temperature>trend.temperature and
    (tonumber(trend.risingTemperature) or 0)+1 or 0
  trend.fallingField=field and trend.field and field<trend.field and
    (tonumber(trend.fallingField) or 0)+1 or 0
  trend.temperature=temperature;trend.field=field
  return trend
end
local function requiresContainment(status)
  status=string.lower(tostring(status or "unknown"))
  local normalized=status:gsub("[^%w]","")
  return status=="online" or status=="running" or status=="stopping" or status=="cooling" or
    normalized=="beyondhope" or normalized=="exploding" or normalized=="meltdown" or
    normalized=="explosionimminent"
end
local automaticSafetyTrend={}
local function calibrationRecoveryComplete(field,temp,outputFlow)
  return tonumber(field) and field>=45 and tonumber(temp) and temp<=COMMISSION_TEMP_LIMIT and
    math.abs(tonumber(outputFlow) or 0)<=50000
end
local function updateAutomaticSafetyVotes(d,trend,commissioning)
  trend=trend or automaticSafetyTrend
  local r=type(d)=="table" and d.reactor or {}
  local status=string.lower(tostring(r.status or "unknown"))
  local live=status=="online" or status=="running"
  local field=pct(r.fieldStrength,r.maxFieldStrength)
  local saturation=pct(r.energySaturation,r.maxEnergySaturation)
  local temperature=tonumber(r.temperature)
  local input=tonumber(d and d.inputFlow) or 0
  local inputCommand=tonumber(d and d.inputSet) or 0
  local output=tonumber(d and d.outputFlow) or 0
  local outputCommand=tonumber(d and d.outputSet) or 0
  local generation=tonumber(r.generationRate) or 0
  local drain=tonumber(r.fieldDrainRate) or 0
  local function count(name,condition)
    trend[name]=condition and (tonumber(trend[name]) or 0)+1 or 0
    return trend[name]
  end
  if not live then
    for _,name in ipairs({"fieldFalling","saturationFalling","injectorShortfall","containmentDeficit","generationDeficit","exportMismatch"}) do trend[name]=0 end
    trend.field=field;trend.saturation=saturation
    return {},0,trend
  end
  count("fieldFalling",field and trend.field and field<trend.field-.01)
  count("saturationFalling",saturation and trend.saturation and saturation<trend.saturation-.01)
  count("injectorShortfall",inputCommand>0 and input<inputCommand*.90)
  count("containmentDeficit",drain>0 and input<drain*1.05)
  -- A live calibration intentionally steps export ahead of the reactor and
  -- already owns a long settling window. Do not count that expected lag as a
  -- second safety fault. A failed zero/close command remains safety-critical.
  count("generationDeficit",not commissioning and output>50000 and generation<output*.90)
  local exportTolerance=math.max(50000,outputCommand*.10)
  count("exportMismatch",(not commissioning or outputCommand<=50000) and
    math.abs(output-outputCommand)>exportTolerance)
  trend.field=field;trend.saturation=saturation
  local votes={}
  local function vote(active,label) if active then votes[#votes+1]=label end end
  vote(field and field<SAFETY_LOW_FIELD,"low field")
  vote((trend.fieldFalling or 0)>=SAFETY_TREND_SAMPLES,"field falling")
  vote((trend.saturationFalling or 0)>=SAFETY_TREND_SAMPLES,"saturation falling")
  vote((trend.injectorShortfall or 0)>=SAFETY_DEFICIT_SAMPLES,"injector shortfall")
  vote((trend.containmentDeficit or 0)>=SAFETY_DEFICIT_SAMPLES,"field power deficit")
  vote((trend.generationDeficit or 0)>=SAFETY_DEFICIT_SAMPLES,"generation below export")
  vote((trend.exportMismatch or 0)>=SAFETY_DEFICIT_SAMPLES,
    outputCommand<=50000 and "export gate failed closed" or "export flow not tracking command")
  vote(temperature and temperature>SAFETY_HIGH_TEMP,"high temperature")
  return votes,#votes,trend
end
local function imminentMeltdown(r,trend)
  trend=trend or meltdownTrend
  local status=string.lower(tostring(r and r.status or "unknown"))
  local normalized=status:gsub("[^%w]","")
  -- Draconic Evolution reports its irreversible terminal state as
  -- `beyond_hope`. It must alarm unconditionally: waiting for a secondary
  -- field/temperature threshold can suppress the only warning that matters.
  if normalized=="beyondhope" or normalized=="exploding" or
     normalized=="meltdown" or normalized=="explosionimminent" then
    return true,"IMMINENT DRACONIC REACTOR EXPLOSION: reactor state "..
      string.upper(status)
  end
  local atRisk=status=="online" or status=="running" or status=="stopping" or status=="cooling"
  if not atRisk then return false end
  local field=pct(r.fieldStrength,r.maxFieldStrength)
  local temperature=tonumber(r.temperature)
  -- A hot core by itself is normal late-cycle operation. Announce a meltdown
  -- cascade only when heat is climbing while containment is simultaneously
  -- low and falling. Three consecutive control samples reject telemetry noise.
  if not (field and field<25 and temperature and temperature>8050 and
      (tonumber(trend.risingTemperature) or 0)>=3 and
      (tonumber(trend.fallingField) or 0)>=3) then return false end
  return true,string.format("IMMINENT DRACONIC REACTOR MELTDOWN: core %.0f C rising, field %.1f%% falling",temperature,field)
end
local function clamp(x) return math.max(0,math.min(1,tonumber(x) or 0)) end
local function fmt(n)
  n=tonumber(n);if not n then return "N/A" end;local u={"","k","M","B","T","Qa"};local i=1
  while math.abs(n)>=1000 and i<#u do n=n/1000;i=i+1 end
  return string.format(math.abs(n)>=100 and "%.0f%s" or "%.2f%s",n,u[i])
end
local function text(t,x,y,s,c) local w=select(1,t.getSize());if y>=1 then t.setCursorPos(x,y);t.setTextColor(c or colors.white);t.write(string.sub(tostring(s),1,math.max(0,w-x+1))) end end
local function replaceLine(t,y,s,c)
  local w=select(1,t.getSize())
  if y<1 then return end
  t.setCursorPos(1,y);t.setBackgroundColor(colors.black);t.write(string.rep(" ",w))
  text(t,1,y,s,c)
end
local function compactMonitor(t,isMonitor) if isMonitor and t and type(t.setTextScale)=="function" then pcall(t.setTextScale,.5) end end
-- Monitor touches report character coordinates. Keep every target on its
-- rendered row so vertically adjacent controls can never steal a press.
local function button(t,x,y,label,c,pad,action)
  local v="["..label.."]";text(t,x,y,v,c or colors.cyan)
  pad=math.max(0,math.floor(tonumber(pad) or 0))
  return {x1=math.max(1,x-pad),x2=x+#v-1+pad,y1=math.max(1,y-pad),y2=y+pad,x=x,y=y,label=label,action=action}
end
local function hit(bs,x,y)
  local picked, distance
  -- Later controls are overlays (for example the unrestricted confirmation
  -- row) and must win if they cover an older control.
  for i=#bs,1,-1 do local b=bs[i]
    if y>=b.y1 and y<=b.y2 and x>=b.x1 and x<=b.x2 then
      local d=math.abs(y-b.y)*100+math.abs(x-(b.x+b.x2)/2)
      if not distance or d<distance then picked,distance=b,d end
    end
  end
  -- A wall monitor can report the neighbouring character at small text
  -- scales. If the exact box missed, accept the nearest control within one
  -- row and three columns instead of making the operator repeatedly tap it.
  if not picked then
    for i=#bs,1,-1 do local b=bs[i]
      if math.abs(y-b.y)<=1 and x>=b.x1-3 and x<=b.x2+3 then
        local d=math.abs(y-b.y)*100+math.abs(x-(b.x+b.x2)/2)
        if not distance or d<distance then picked,distance=b,d end
      end
    end
  end
  return picked and (picked.action or picked.label)
end
local function vertical(t,x,y,h,label,now,maximum,c)
  local f=maximum and clamp((tonumber(now) or 0)/maximum) or 0;text(t,x,y,label,colors.lightGray)
  for row=1,h do t.setCursorPos(x,y+row);t.setBackgroundColor(row>h-math.max(1,math.floor(h*f)) and c or colors.gray);t.write("    ") end
  t.setBackgroundColor(colors.black);text(t,x,y+h+1,string.format("%3.0f%%",f*100),c)
end
local function normalizeManualEfficiency(c)
  c.efficiencyProfile=tostring(c.efficiencyProfile or "BALANCED")
  c.efficiencyFieldEnabled=c.efficiencyFieldEnabled~=false
  c.efficiencyFieldFloor=math.max(5,math.min(90,tonumber(c.efficiencyFieldFloor) or 10))
  c.efficiencyFieldCeiling=math.max(c.efficiencyFieldFloor+5,
    math.min(99,tonumber(c.efficiencyFieldCeiling) or 25))
  c.efficiencyTrendEnabled=c.efficiencyTrendEnabled~=false
  c.efficiencyTempEnabled=c.efficiencyTempEnabled~=false
  c.efficiencyTempLimit=math.max(1000,tonumber(c.efficiencyTempLimit) or 7500)
  local thermalTolerance=tonumber(c.efficiencyThermalTolerancePercent)
  local validThermalTolerance=false
  for _,allowed in ipairs(EFFICIENCY_THERMAL_TOLERANCES) do
    if thermalTolerance==allowed then validThermalTolerance=true;break end
  end
  c.efficiencyThermalTolerancePercent=validThermalTolerance and thermalTolerance or 2
  c.efficiencySaturationEnabled=c.efficiencySaturationEnabled~=false
  c.efficiencySaturationFloor=math.max(0,math.min(99,tonumber(c.efficiencySaturationFloor) or 40))
  c.efficiencyDeliveryEnabled=c.efficiencyDeliveryEnabled~=false
  c.efficiencyInterval=math.max(5,tonumber(c.efficiencyInterval) or 30)
  c.efficiencyIncreasePercent=math.max(.1,tonumber(c.efficiencyIncreasePercent) or 1)
  c.efficiencyFailureResponse=tostring(c.efficiencyFailureResponse or "STEP BACK")
  c.efficiencyRollbackPercent=math.max(.1,tonumber(c.efficiencyRollbackPercent) or 10)
  c.efficiencyInjectorEnabled=c.efficiencyInjectorEnabled~=false
  c.efficiencyInjectorStep=math.max(1000,tonumber(c.efficiencyInjectorStep) or 50000)
  return c
end
local function load()
  local d={mode="AUTO",request="OFF",rated=nil,commissioned=false,commissioning=false,commissionFlow=nil,commissionSamples=0,commissionShortfallSamples=0,commissionSettleSamples=0,commissionFieldInput=nil,commissionFieldTuneSamples=0,commissionLastSafe=nil,recovery=false,arm=0,initialRequested=false,startActivated=false,liveGatesSelected=false,refuelMaintenance=false,refuelPhase=nil,message="Automatic safe supervision"}
  local s
  -- A world save or chunk unload can interrupt a direct file replacement. Use
  -- the first intact checkpoint, including the pending/backup copies left by
  -- an interrupted atomic save, instead of silently returning factory state.
  for _,path in ipairs({SETTINGS,SETTINGS_PENDING,SETTINGS_BACKUP}) do
    if fs.exists(path) then local ok,value=pcall(dofile,path);if ok and type(value)=="table" then s=value;break end end
  end
  if not s then return normalizeManualEfficiency(d) end
  d.mode=(s.mode=="ASSISTED" or s.mode=="UNRESTRICTED") and s.mode or "AUTO";d.request=(FRACTION[s.request] or s.request=="MANUAL" or s.request=="OVERDRIVE" or s.request=="IDLE") and s.request or "OFF";d.rated=tonumber(s.rated);d.lifecycleCeilings=type(s.lifecycleCeilings)=="table" and s.lifecycleCeilings or {};d.currentCycleCeilings=type(s.currentCycleCeilings)=="table" and s.currentCycleCeilings or {};d.injectorBaseline=positive(s.injectorBaseline);d.manualField=positive(s.manualField);d.manualExport=positive(s.manualExport) or 0;d.overdriveField=positive(s.overdriveField);d.overdriveExport=positive(s.overdriveExport);d.commissioned=s.commissioned==true;d.commissioning=s.commissioning==true;d.commissionFlow=positive(s.commissionFlow);d.commissionSamples=math.max(0,math.floor(tonumber(s.commissionSamples) or 0));d.commissionShortfallSamples=math.max(0,math.floor(tonumber(s.commissionShortfallSamples) or 0));d.commissionSettleSamples=math.max(0,math.floor(tonumber(s.commissionSettleSamples) or 0));d.commissionFieldInput=positive(s.commissionFieldInput);d.commissionFieldTuneSamples=math.max(0,math.floor(tonumber(s.commissionFieldTuneSamples) or 0));d.commissionLastSafe=positive(s.commissionLastSafe);d.recovery=s.recovery==true;d.lifecycleApplied=positive(s.lifecycleApplied);d.lifecycleFieldApplied=positive(s.lifecycleFieldApplied);d.lifecycleSamples=math.max(0,math.floor(tonumber(s.lifecycleSamples) or 0));d.lifecycleBandKey=s.lifecycleBandKey and tostring(s.lifecycleBandKey) or nil;d.lifecycleStartField=tonumber(s.lifecycleStartField);d.fieldTuneSamples=math.max(0,math.floor(tonumber(s.fieldTuneSamples) or 0));d.lastFuelConversion=tonumber(s.lastFuelConversion);d.overdriveApplied=tonumber(s.overdriveApplied);d.refuelMaintenance=s.refuelMaintenance==true;d.refuelPhase=d.refuelMaintenance and tostring(s.refuelPhase or "shutdown") or nil;d.safetyLockout=s.safetyLockout==true;d.lastSafetyTrip=s.lastSafetyTrip and tostring(s.lastSafetyTrip) or nil;d.message=tostring(s.message or d.message)
  d.manualEfficiencyEnabled=s.manualEfficiencyEnabled==true;d.efficiencyOutputCommand=positive(s.efficiencyOutputCommand);d.efficiencyFieldCommand=positive(s.efficiencyFieldCommand)
  d.efficiencyPendingExport=positive(s.efficiencyPendingExport);d.efficiencyPendingSince=tonumber(s.efficiencyPendingSince);d.efficiencyPendingBaseFlow=tonumber(s.efficiencyPendingBaseFlow);d.efficiencyPendingBaseGeneration=tonumber(s.efficiencyPendingBaseGeneration);d.efficiencyLastStep=tonumber(s.efficiencyLastStep);d.efficiencyFieldResponseUntil=tonumber(s.efficiencyFieldResponseUntil)
  d.efficiencyThermalCandidateOutput=positive(s.efficiencyThermalCandidateOutput);d.efficiencyThermalSoakUntil=tonumber(s.efficiencyThermalSoakUntil);d.efficiencyThermalStrikes=math.max(0,math.floor(tonumber(s.efficiencyThermalStrikes) or 0));d.efficiencyCooldownUntil=tonumber(s.efficiencyCooldownUntil)
  d.efficiencyProfile=s.efficiencyProfile;d.efficiencyFieldEnabled=s.efficiencyFieldEnabled;d.efficiencyFieldFloor=s.efficiencyFieldFloor;d.efficiencyFieldCeiling=s.efficiencyFieldCeiling;d.efficiencyTrendEnabled=s.efficiencyTrendEnabled;d.efficiencyTempEnabled=s.efficiencyTempEnabled;d.efficiencyTempLimit=s.efficiencyTempLimit;d.efficiencyThermalTolerancePercent=s.efficiencyThermalTolerancePercent;d.efficiencySaturationEnabled=s.efficiencySaturationEnabled;d.efficiencySaturationFloor=s.efficiencySaturationFloor;d.efficiencyDeliveryEnabled=s.efficiencyDeliveryEnabled;d.efficiencyInterval=s.efficiencyInterval;d.efficiencyIncreasePercent=s.efficiencyIncreasePercent;d.efficiencyFailureResponse=s.efficiencyFailureResponse;d.efficiencyRollbackPercent=s.efficiencyRollbackPercent;d.efficiencyInjectorEnabled=s.efficiencyInjectorEnabled;d.efficiencyInjectorStep=s.efficiencyInjectorStep
  return normalizeManualEfficiency(d)
end
local PERSIST_FIELDS={
  "mode","request","rated","lifecycleCeilings","currentCycleCeilings","injectorBaseline",
  "manualField","manualExport","overdriveField","overdriveExport","commissioned","commissioning",
  "commissionFlow","commissionSamples","commissionShortfallSamples","commissionSettleSamples",
  "commissionFieldInput","commissionFieldTuneSamples","commissionLastSafe","recovery",
  "lifecycleApplied","lifecycleFieldApplied","lifecycleSamples","lifecycleBandKey","lifecycleStartField",
  "lifecycleLastSampleAt","lifecycleNextProbeAt","fieldTuneSamples","lastFuelConversion","overdriveApplied",
  "refuelMaintenance","refuelPhase","safetyLockout","lastSafetyTrip","message",
  "lastAppliedCommandRevision","lastCommandStatus","lastCommandDetail","remoteLevel","remoteTarget",
  "remoteApplied","remotePrimed","manualEfficiencyEnabled","efficiencyOutputCommand","efficiencyFieldCommand",
  "efficiencyPendingExport","efficiencyPendingSince","efficiencyPendingBaseFlow","efficiencyPendingBaseGeneration",
  "efficiencyLastStep","efficiencyFieldResponseUntil","efficiencyThermalCandidateOutput","efficiencyThermalSoakUntil",
  "efficiencyThermalStrikes","efficiencyCooldownUntil",
  "efficiencyProfile","efficiencyFieldEnabled","efficiencyFieldFloor","efficiencyFieldCeiling",
  "efficiencyTrendEnabled","efficiencyTempEnabled","efficiencyTempLimit","efficiencyThermalTolerancePercent","efficiencySaturationEnabled",
  "efficiencySaturationFloor","efficiencyDeliveryEnabled","efficiencyInterval","efficiencyIncreasePercent",
  "efficiencyFailureResponse","efficiencyRollbackPercent","efficiencyInjectorEnabled","efficiencyInjectorStep",
}
local function persistentState(c)
  local state={}
  for _,key in ipairs(PERSIST_FIELDS) do
    local value=c[key]
    if value~=nil then state[key]=value end
  end
  return state
end
local function checkpointYield()
  if type(os.queueEvent)~="function" or type(os.pullEvent)~="function" then return end
  local event="helios_guardian_checkpoint_"..tostring(os.getComputerID and os.getComputerID() or "local")
  os.queueEvent(event);os.pullEvent(event)
end
local saveInProgress=false
local function save(c)
  -- save() yields so the CC watchdog cannot kill a long serialization. Other
  -- workers may request a save during that yield, so serialize rotations or
  -- they can move/delete one another's shared .new checkpoint.
  if saveInProgress then return false,"checkpoint already in progress" end
  saveInProgress=true
  local ok,reason=pcall(function()
    local parent=fs.getDir(SETTINGS);if parent~="" and not fs.exists(parent) then fs.makeDir(parent) end
    local h=fs.open(SETTINGS_PENDING,"w");if not h then error("could not open pending checkpoint",0) end
    -- Never serialize live/transient controller state. Besides being unnecessary
    -- after a restart, an accidentally retained table can make ComputerCraft's
    -- cooperative watchdog terminate the entire controller while checkpointing.
    h.write("return "..textutils.serialize(persistentState(c)));h.close()
    checkpointYield()
    -- Keep the previous valid checkpoint until the replacement has been fully
    -- written. load() can recover either side of an interrupted rotation.
    if fs.exists(SETTINGS_BACKUP) then fs.delete(SETTINGS_BACKUP) end
    if fs.exists(SETTINGS) then fs.move(SETTINGS,SETTINGS_BACKUP) end
    checkpointYield()
    if not fs.exists(SETTINGS_PENDING) then error("pending checkpoint disappeared during rotation",0) end
    fs.move(SETTINGS_PENDING,SETTINGS)
    if fs.exists(SETTINGS_BACKUP) then fs.delete(SETTINGS_BACKUP) end
  end)
  saveInProgress=false
  if not ok then
    guardianRecord("log.guardian_checkpoint","error",{reason=tostring(reason)},{"Guardian checkpoint failed",tostring(reason)})
    return false,tostring(reason)
  end
  return true
end

-- Mail already accepted by this facility survives a Guardian reboot. The
-- wider settings loader predates remote dispatch and intentionally filters
-- transient fields, so restore only the durable mailbox receipt and intent.
local function mailboxHasRemoteDemand(saved)
  return type(saved)=="table" and saved.lastCommandStatus=="accepted" and
    FRACTION[tostring(saved.remoteLevel or "")]~=nil and
    tostring(saved.remoteLevel)~="OFF"
end
local function restoreMailbox(c)
  local saved
  for _,path in ipairs({SETTINGS,SETTINGS_PENDING,SETTINGS_BACKUP}) do
    if fs.exists(path) then
      local ok,value=pcall(dofile,path)
      if ok and type(value)=="table" then saved=value;break end
    end
  end
  if not saved then return end
  c.lastAppliedCommandRevision=tonumber(saved.lastAppliedCommandRevision)
  c.lastCommandStatus=saved.lastCommandStatus and tostring(saved.lastCommandStatus) or nil
  c.lastCommandDetail=saved.lastCommandDetail and tostring(saved.lastCommandDetail) or nil
  c.lifecycleLastSampleAt=tonumber(saved.lifecycleLastSampleAt)
  c.lifecycleNextProbeAt=tonumber(saved.lifecycleNextProbeAt)
  -- alpha.21 and older shutdown cleanup wrote request=OFF but left the
  -- accepted mailbox revision and remote level intact. Recover that durable
  -- intent as well as normally persisted REMOTE state.
  if saved.request=="REMOTE" or mailboxHasRemoteDemand(saved) then
    c.request="REMOTE";c.remoteLevel=tostring(saved.remoteLevel)
    c.remoteTarget=positive(saved.remoteTarget);c.remoteApplied=tonumber(saved.remoteApplied)
    c.remotePrimed=saved.remotePrimed==true
  elseif saved.request=="IDLE" and c.lastAppliedCommandRevision then
    c.request="IDLE"
  end
end

local function lifecycleBand(r)
  local conversion=pct(r.fuelConversion,r.maxFuelConversion) or 0
  local band=math.floor(math.max(0,math.min(99.999,conversion))/LIFECYCLE_BAND)*LIFECYCLE_BAND
  return band,tostring(band)
end
local function lifecycleCeiling(c,r)
  c.lifecycleCeilings=type(c.lifecycleCeilings)=="table" and c.lifecycleCeilings or {}
  local band,key=lifecycleBand(r)
  local proven=tonumber(c.rated) or 0
  -- A later band inherits the best earlier proof, but a new fuel cycle never
  -- inherits a late-cycle ceiling from a higher conversion band.
  for prior=0,band,LIFECYCLE_BAND do
    local profile=c.lifecycleCeilings[tostring(prior)]
    proven=math.max(proven,tonumber(type(profile)=="table" and profile.export or profile) or 0)
  end
  return proven,key,band
end
local function lifecycleUnsafe(field,temp)
  field,temp=tonumber(field) or 0,tonumber(temp) or math.huge
  return temp>LIFECYCLE_ROLLBACK_TEMP or
    (temp>LIFECYCLE_TEMP_LIMIT and field<LIFECYCLE_LEEWAY_FIELD)
end
local function thermalHoldRequired(c,temp)
  temp=tonumber(temp) or math.huge
  if temp>LIFECYCLE_ROLLBACK_TEMP then c.thermalHold=true end
  if c.thermalHold and temp<=LIFECYCLE_PROBE_TEMP then c.thermalHold=false end
  return c.thermalHold==true
end
local function lifecycleNow(r)
  -- Draconic's sampleTime is telemetry metadata, not a monotonic wall clock;
  -- treating it as one makes fifteen-minute waits expire or rewind instantly.
  -- Tests may inject deterministic sample times, but live scheduling always
  -- uses the computer clock shared by adaptive and manual-efficiency timers.
  if rawget(_G,"HELIOS_GUARDIAN_TEST") and tonumber(r and r.sampleTime) then
    return tonumber(r.sampleTime)
  end
  return os.epoch and os.epoch("utc")/1000 or os.clock()
end
local function revokeLifecycleBandProof(c,r)
  c.lifecycleCeilings=type(c.lifecycleCeilings)=="table" and c.lifecycleCeilings or {}
  c.currentCycleCeilings=type(c.currentCycleCeilings)=="table" and c.currentCycleCeilings or {}
  local band,key=lifecycleBand(r)
  c.currentCycleCeilings[key]=nil;c.lifecycleCeilings[key]=nil
  local fallback=tonumber(c.rated) or 0
  for prior=0,band-LIFECYCLE_BAND,LIFECYCLE_BAND do
    fallback=math.max(fallback,tonumber(c.currentCycleCeilings[tostring(prior)]) or 0)
    local profile=c.lifecycleCeilings[tostring(prior)]
    fallback=math.max(fallback,tonumber(type(profile)=="table" and profile.export or profile) or 0)
  end
  c.lifecycleApplied=fallback;c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
  c.lifecycleNextProbeAt=lifecycleNow(r)+LIFECYCLE_PROBE_INTERVAL
  return fallback,key
end
local function lifecycleTarget(c,r)
  local now=lifecycleNow(r)
  local historical,key,band=lifecycleCeiling(c,r)
  c.currentCycleCeilings=type(c.currentCycleCeilings)=="table" and c.currentCycleCeilings or {}
  local conversion=pct(r.fuelConversion,r.maxFuelConversion) or 0
  if tonumber(c.lastFuelConversion) and conversion+2<tonumber(c.lastFuelConversion) then
    c.currentCycleCeilings={};c.lifecycleApplied=tonumber(c.rated) or 0;c.lifecycleFieldApplied=positive(c.injectorBaseline)
    c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleNextProbeAt=now+LIFECYCLE_PROBE_INTERVAL
    c.fieldTuneSamples=0;c.lifecycleBandKey=nil;c.message=tr("guardian.fresh_core",nil,"Fresh fuel cycle detected; returning to commissioned baseline")
  end
  c.lastFuelConversion=conversion
  local proven=tonumber(c.rated) or 0
  for prior=0,band,LIFECYCLE_BAND do
    proven=math.max(proven,tonumber(c.currentCycleCeilings[tostring(prior)]) or 0)
  end
  if c.lifecycleBandKey~=key then
    local previousBand=tonumber(c.lifecycleBandKey)
    c.lifecycleBandKey=key
    if previousBand and band<previousBand then c.lifecycleApplied=tonumber(c.rated) or 0
    else c.lifecycleApplied=math.max(tonumber(c.rated) or 0,math.min(tonumber(c.lifecycleApplied) or proven,historical)) end
    c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil;c.fieldTuneSamples=0
    c.lifecycleNextProbeAt=now+LIFECYCLE_PROBE_INTERVAL
  end
  local applied=math.max(proven,tonumber(c.lifecycleApplied) or proven)
  local field=pct(r.fieldStrength,r.maxFieldStrength) or 0
  local temp=tonumber(r.temperature) or math.huge
  local generation=tonumber(r.generationRate) or 0
  -- Never begin or advance an adaptive proof above 7,800 C. A candidate may
  -- coast inside the 300 C measurement/thermal-lag buffer, but crossing 8,100 C
  -- rolls it back and starts a fresh fifteen-minute cooldown.
  local temperatureUnsafe=lifecycleUnsafe(field,temp)
  if field<LIFECYCLE_FIELD_FLOOR or temperatureUnsafe then
    -- A delayed thermal peak can arrive after a trial's proof window. Once it
    -- crosses the rollback ceiling, that point was never safe: revoke the
    -- current fuel-band proof so MAX cannot repeatedly restore it.
    if temp>LIFECYCLE_ROLLBACK_TEMP then
      proven=revokeLifecycleBandProof(c,r)
    end
    c.lifecycleApplied=proven;c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
    c.lifecycleNextProbeAt=now+LIFECYCLE_PROBE_INTERVAL
    return proven,"adaptive rollback to proven band ceiling"
  end
  if temp>LIFECYCLE_PROBE_TEMP then
    c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
    c.lifecycleNextProbeAt=math.max(tonumber(c.lifecycleNextProbeAt) or 0,now+LIFECYCLE_PROBE_INTERVAL)
    return applied,"adaptive testing paused above 7800 C; retry in 15 min after cooling"
  end
  if applied<=proven then
    c.lifecycleNextProbeAt=tonumber(c.lifecycleNextProbeAt) or now+LIFECYCLE_PROBE_INTERVAL
    if now<c.lifecycleNextProbeAt then
      return proven,"next adaptive calibration in "..math.max(1,math.ceil((c.lifecycleNextProbeAt-now)/60)).." min"
    end
    applied=math.max(proven+LIFECYCLE_MIN_STEP,math.floor(proven*LIFECYCLE_STEP_RATIO))
    c.lifecycleApplied=applied;c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
  end
  if field>=LIFECYCLE_PROBE_FIELD and generation>=applied*.9 then
    local lastSample=tonumber(c.lifecycleLastSampleAt)
    if lastSample and now-lastSample<LIFECYCLE_SAMPLE_INTERVAL then
      return applied,"proving adaptive ceiling in "..band.."% fuel band ("..(tonumber(c.lifecycleSamples) or 0).."/"..LIFECYCLE_PROOF_SAMPLES..")"
    end
    c.lifecycleLastSampleAt=now
    c.lifecycleSamples=(tonumber(c.lifecycleSamples) or 0)+1
    c.lifecycleStartField=tonumber(c.lifecycleStartField) or field
    if c.lifecycleSamples>=LIFECYCLE_PROOF_SAMPLES then
      if field>=c.lifecycleStartField-LIFECYCLE_FIELD_DRIFT then
        c.currentCycleCeilings[key]=math.max(tonumber(c.currentCycleCeilings[key]) or 0,applied)
        local old=c.lifecycleCeilings[key];local oldExport=tonumber(type(old)=="table" and old.export or old) or 0
        c.lifecycleCeilings[key]={export=math.max(oldExport,applied),fieldInput=positive(c.lifecycleFieldApplied) or positive(c.injectorBaseline),field=field,temperature=temp,conversion=conversion}
        proven=math.max(proven,applied)
        c.lifecycleApplied=proven;c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
        c.lifecycleNextProbeAt=now+LIFECYCLE_PROBE_INTERVAL
        return proven,"proved "..fmt(proven).." RF/t in "..band.."% fuel band; next adaptive calibration in 15 min"
      end
      c.lifecycleApplied=proven;c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
      c.lifecycleNextProbeAt=now+LIFECYCLE_PROBE_INTERVAL
      return proven,"field trend declined; holding proven band ceiling"
    end
    return applied,"proving adaptive ceiling in "..band.."% fuel band ("..c.lifecycleSamples.."/"..LIFECYCLE_PROOF_SAMPLES..")"
  end
  c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
  return applied,"adaptive ceiling held until field and generation stabilize"
end
local function lifecycleFieldTarget(c,r,baseline)
  local field=pct(r.fieldStrength,r.maxFieldStrength) or 0
  local applied=positive(c.lifecycleFieldApplied) or positive(baseline) or MINIMUM_FIELD_INPUT
  local generation=tonumber(r.generationRate) or 0
  c.fieldTuneSamples=(tonumber(c.fieldTuneSamples) or 0)+1
  c.fieldTuneStart=tonumber(c.fieldTuneStart) or field
  if field<35 then
    applied=math.max(applied+LIFECYCLE_MIN_STEP,math.floor(applied*(1+FIELD_RECOVERY_RATIO)))
    c.fieldTuneSamples=0;c.fieldTuneStart=field
  elseif c.fieldTuneSamples>=((tonumber(r.temperature) or 0)>LIFECYCLE_PROBE_TEMP and 5 or FIELD_TUNE_SAMPLES) then
    local drift=field-c.fieldTuneStart
    local hot=(tonumber(r.temperature) or 0)>LIFECYCLE_PROBE_TEMP
    -- Reduce containment cost only after the reactor proves a genuine power
    -- surplus while containment is full and stable/rising. Never optimize the
    -- field merely because it has not fallen yet.
    -- During a thermal hold, however, a falling field that is still above the
    -- 35% target is the intended response; do not undo the trim until the
    -- containment floor is actually reached.
    if field>LIFECYCLE_PROBE_FIELD and (hot or (drift>=-.5 and generation>=applied*1.05)) then
      local trim=hot and .05 or FIELD_TUNE_RATIO
      applied=math.max(MINIMUM_FIELD_INPUT,math.floor(applied*(1-trim)))
    elseif drift<-.5 and not hot then
      applied=math.max(applied+LIFECYCLE_MIN_STEP,math.floor(applied*(1+FIELD_RECOVERY_RATIO)))
    end
    c.fieldTuneSamples=0;c.fieldTuneStart=field
  end
  c.lifecycleFieldApplied=applied
  return applied
end

local function emergencyFieldTarget(c,r,baseline)
  local proven=positive(baseline) or MINIMUM_FIELD_INPUT
  local current=positive(c.lifecycleFieldApplied) or proven
  local drain=positive(r.fieldDrainRate) or 0
  -- A live low-field core needs recovery headroom, not a shutdown. Closing
  -- export removes its avoidable load while 150% of measured drain gives the
  -- field enough positive flow to rebuild instead of hovering at the edge.
  return math.ceil(math.max(proven,current*1.25,drain*1.50,MINIMUM_FIELD_INPUT))
end

local function beginRefuelMaintenance(c,automatic)
  c.refuelMaintenance=true;c.refuelPhase="shutdown";c.request="OFF"
  c.initialRequested=false;c.startActivated=false;c.commissioning=false;c.recovery=false
  c.remoteTarget=nil;c.remoteLevel=nil;c.remoteApplied=nil;c.remotePrimed=nil
  c.message=automatic and "REFUEL MAINTENANCE: 1% reserve reached; automatic controlled shutdown" or
    "REFUEL MAINTENANCE: operator requested controlled shutdown"
end
local function resetAfterRefuel(c)
  c.refuelMaintenance=false;c.refuelPhase=nil;c.mode="AUTO";c.request="OFF"
  c.rated=nil;c.commissioned=false;c.commissioning=false;c.commissionFlow=nil
  c.commissionSamples=0;c.commissionShortfallSamples=0;c.commissionSettleSamples=0
  c.commissionFieldInput=nil;c.commissionFieldTuneSamples=0;c.commissionLastSafe=nil
  c.recovery=false;c.safetyRecovery=nil;c.fieldRecovery=false;c.initialRequested=false;c.startActivated=false
  c.safetyLockout=false;c.lastSafetyTrip=nil
  c.injectorBaseline=SAFE_INJECTOR_BASELINE;c.lifecycleCeilings={};c.currentCycleCeilings={}
  c.lifecycleApplied=nil;c.lifecycleFieldApplied=nil;c.lifecycleSamples=0;c.lifecycleBandKey=nil
  c.lifecycleStartField=nil;c.fieldTuneSamples=0;c.lastFuelConversion=nil;c.overdriveApplied=nil
  c.manualField=nil;c.manualExport=0;c.overdriveField=nil;c.overdriveExport=nil;c.manualEfficiencyEnabled=false
  c.remoteTarget=nil;c.remoteLevel=nil;c.remoteApplied=nil;c.remotePrimed=nil
  c.message="REFUEL VERIFIED: learned reactor profile cleared; fresh calibration required"
end

local function resetManualEfficiencyRuntime(c,preserveTargets)
  local output=preserveTargets and c.efficiencyOutputCommand or nil
  local field=preserveTargets and c.efficiencyFieldCommand or nil
  c.efficiencyOutputCommand=nil;c.efficiencyFieldCommand=nil;c.efficiencyStableSince=nil
  c.efficiencyPendingExport=nil;c.efficiencyPendingSince=nil;c.efficiencyPendingBaseFlow=nil
  c.efficiencyPendingBaseGeneration=nil;c.efficiencyLastStep=nil;c.efficiencyLastRollback=nil
  c.efficiencyLastInjectorTune=nil;c.efficiencyPriorField=nil;c.efficiencyFieldResponseUntil=nil
  c.efficiencyThermalCandidateOutput=nil;c.efficiencyThermalSoakUntil=nil
  c.efficiencyThermalStrikes=0;c.efficiencyCooldownUntil=nil
  c.efficiencyPaused=false;c.efficiencyStatus="IDLE"
  c.efficiencyOutputCommand=output;c.efficiencyFieldCommand=field
end
local function setManualEfficiency(c,d,enabled)
  normalizeManualEfficiency(c)
  if enabled then
    if c.mode~="UNRESTRICTED" then return false,"Unrestricted control is required" end
    resetManualEfficiencyRuntime(c)
    c.manualEfficiencyEnabled=true
    -- The Flux Gate API may expose its redstone-low fallback (normally the
    -- old 1.9M containment baseline) when getFlowOverride is unavailable.
    -- Guardian's accepted manual pair is therefore the authoritative handoff;
    -- telemetry is only a fallback when no manual command exists.
    c.efficiencyOutputCommand=positive(c.manualExport) or positive(d and d.outputSet) or positive(d and d.outputFlow) or 0
    c.efficiencyFieldCommand=positive(c.manualField) or positive(d and d.inputFlow) or positive(d and d.inputSet) or positive(c.injectorBaseline)
    -- Overdrive is the durable recovery preset for unrestricted manual work.
    -- Automatic calibration and its learned ceiling remain entirely separate.
    c.overdriveField=c.efficiencyFieldCommand;c.overdriveExport=c.efficiencyOutputCommand
    local now=lifecycleNow(d and d.reactor or {});c.efficiencyLastRollback=now;c.efficiencyLastInjectorTune=now
    c.manualExport=c.efficiencyOutputCommand;c.manualField=c.efficiencyFieldCommand;c.request="MANUAL"
    c.message="Manual efficiency Guardian ON: evaluating operator rules"
    return true,c.message
  end
  c.manualEfficiencyEnabled=false
  local field=positive(c.efficiencyFieldCommand) or positive(c.manualField) or positive(d and d.inputFlow) or positive(d and d.inputSet) or c.injectorBaseline
  local output=positive(c.efficiencyOutputCommand) or positive(c.manualExport) or positive(d and d.outputSet) or positive(d and d.outputFlow) or 0
  resetManualEfficiencyRuntime(c);c.manualField=field;c.manualExport=output
  c.request="MANUAL";c.overdriveApplied=0;c.liveGatesSelected=true
  c.message="Manual efficiency Guardian OFF: live gates frozen for manual control"
  return true,c.message
end
local function manualEfficiencyTargets(c,d)
  normalizeManualEfficiency(c)
  local r=d.reactor or {};local now=lifecycleNow(r)
  local field=pct(r.fieldStrength,r.maxFieldStrength) or 0
  local temp=tonumber(r.temperature) or math.huge
  local saturation=pct(r.energySaturation,r.maxEnergySaturation) or 0
  local flow=tonumber(d.outputFlow) or 0;local generation=tonumber(r.generationRate) or 0
  local fuel=pct((tonumber(r.maxFuelConversion) or 0)-(tonumber(r.fuelConversion) or 0),r.maxFuelConversion)
  local fuelReserveBlocked=fuel~=nil and fuel<=MINIMUM_FUEL
  local outputSet=tonumber(d.outputSet) or 0
  local output=tonumber(c.efficiencyOutputCommand) or tonumber(c.manualExport) or outputSet
  local injector=positive(c.efficiencyFieldCommand) or positive(c.manualField) or positive(d.inputFlow) or positive(d.inputSet) or positive(c.injectorBaseline) or MINIMUM_FIELD_INPUT
  local thermalAccepted=false
  local previousField=tonumber(c.efficiencyPriorField);c.efficiencyPriorField=field
  local fieldFalling=previousField and field<previousField-.2
  local outputIncreased=false
  local fieldSupportStatus
  local thermalLimit=tonumber(c.efficiencyTempLimit) or 7500
  local thermalToleranceCeiling=thermalLimit*(1+c.efficiencyThermalTolerancePercent/100)
  local fieldFloor=tonumber(c.efficiencyFieldFloor) or 10
  local fieldCeiling=tonumber(c.efficiencyFieldCeiling) or 25
  local fieldRecoveryMargin=math.min(fieldCeiling,fieldFloor+3)
  local fieldBelowFloor=c.efficiencyFieldEnabled and field<=fieldFloor
  local fieldNearFloor=c.efficiencyFieldEnabled and field<=fieldRecoveryMargin
  local trendBlocked=c.efficiencyTrendEnabled and fieldFalling
  local temperatureBlocksProbe=c.efficiencyTempEnabled and temp>thermalLimit
  local saturationBlocked=c.efficiencySaturationEnabled and saturation<c.efficiencySaturationFloor
  local deliveryBlocked=false
  local reasons={}
  if fieldBelowFloor then reasons[#reasons+1]=string.format("field %.1f%% <= %.1f%% hard floor",field,fieldFloor)
  elseif fieldNearFloor and fieldFalling then reasons[#reasons+1]=string.format("field %.1f%% falling near %.1f%% floor",field,fieldFloor) end
  if fuelReserveBlocked then reasons[#reasons+1]=string.format("fuel reserve %.1f%% <= %.1f%%",fuel,MINIMUM_FUEL) end
  if trendBlocked then reasons[#reasons+1]="field trend falling" end
  if temperatureBlocksProbe then reasons[#reasons+1]=string.format("temperature %.0f > %.0f C probe threshold",temp,thermalLimit) end
  if saturationBlocked then reasons[#reasons+1]=string.format("saturation %.1f%% < %.1f%%",saturation,c.efficiencySaturationFloor) end
  if c.efficiencyDeliveryEnabled then
    -- getFlowOverride is absent or stale in some Flux Gate builds and read()
    -- then sees the redstone-low fallback instead. Compare measured delivery
    -- with Guardian's own active command, which is also what the UI displays.
    local tolerance=math.max(50000,math.abs(output)*.15)
    deliveryBlocked=math.abs(flow-output)>tolerance
    if deliveryBlocked then reasons[#reasons+1]="export delivery not tracking Guardian command" end
  end
  -- The lower edge is a safety floor, never an efficiency target. Recover
  -- before the field crosses it and abandon any unproved export immediately
  -- once it does. This remains part of the explicitly enabled manual
  -- efficiency governor; unrestricted mode itself still has no hidden safety.
  if c.efficiencyInjectorEnabled and (fieldBelowFloor or (fieldNearFloor and fieldFalling)) and
      now-(tonumber(c.efficiencyLastInjectorTune) or -math.huge)>=1 then
    local drain=positive(r.fieldDrainRate) or 0
    local recoveryStep=math.max(c.efficiencyInjectorStep,math.ceil(drain*1.15-injector),0)
    injector=injector+recoveryStep;c.efficiencyLastInjectorTune=now
    c.efficiencyFieldCommand=injector;c.manualField=injector;c.overdriveField=injector
    fieldSupportStatus=string.format("FIELD RECOVERY: %.1f%%; injector +%s RF/t",field,fmt(recoveryStep))
    if fieldBelowFloor then
      output=positive(c.overdriveExport) or math.max(0,output-(tonumber(c.efficiencyLastStep) or 0))
      c.efficiencyOutputCommand=output;c.manualExport=output
      c.efficiencyPendingExport=nil;c.efficiencyPendingSince=nil;c.efficiencyThermalCandidateOutput=nil
      c.efficiencyThermalSoakUntil=nil;c.efficiencyFieldResponseUntil=nil;c.efficiencyLastStep=0
      c.efficiencyStableSince=nil
    end
    guardianRecord("log.guardian_command","critical",{mode="manual_efficiency",field=field,
      floor=fieldFloor,injector=injector,output=output},{fieldSupportStatus})
  end
  local cooldownUntil=tonumber(c.efficiencyCooldownUntil)
  if cooldownUntil and now<cooldownUntil then
    output=positive(c.overdriveExport) or output
    c.efficiencyOutputCommand=output;c.efficiencyFieldCommand=injector
    c.efficiencyStatus="THERMAL COOLDOWN: holding verified point; retry in "..math.ceil(cooldownUntil-now).."s"
    return injector,output,c.efficiencyStatus,reasons
  elseif cooldownUntil then
    c.efficiencyCooldownUntil=nil;c.efficiencyThermalStrikes=0;c.efficiencyStableSince=now
    guardianRecord("log.guardian_command","info",{mode="manual_efficiency",output=output},
      {"Thermal cooldown complete; cautious probing resumed"})
  end
  local activeThermalProbe=positive(c.efficiencyThermalCandidateOutput) or positive(c.efficiencyPendingExport)
  if activeThermalProbe and c.efficiencyTempEnabled and temp>thermalToleranceCeiling then
    c.efficiencyThermalStrikes=math.min(EFFICIENCY_THERMAL_STRIKES,(tonumber(c.efficiencyThermalStrikes) or 0)+1)
    output=positive(c.overdriveExport) or math.max(0,output-(tonumber(c.efficiencyLastStep) or 0))
    c.efficiencyOutputCommand=output;c.manualExport=output
    c.efficiencyPendingExport=nil;c.efficiencyPendingSince=nil;c.efficiencyThermalCandidateOutput=nil
    c.efficiencyThermalSoakUntil=nil;c.efficiencyFieldResponseUntil=nil;c.efficiencyLastStep=0
    c.efficiencyStableSince=nil;c.efficiencyLastRollback=now
    if c.efficiencyThermalStrikes>=EFFICIENCY_THERMAL_STRIKES then
      c.efficiencyCooldownUntil=now+EFFICIENCY_THERMAL_COOLDOWN
      c.efficiencyStatus="THERMAL COOLDOWN: 3 rejected probes; holding verified point for 15m"
      guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",temperature=temp,
        limit=thermalLimit,tolerance_ceiling=thermalToleranceCeiling,strikes=c.efficiencyThermalStrikes,cooldown=EFFICIENCY_THERMAL_COOLDOWN,output=output},
        {c.efficiencyStatus})
    else
      c.efficiencyStatus="THERMAL REJECT "..c.efficiencyThermalStrikes.."/3: restored verified Overdrive point"
      guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",temperature=temp,
        limit=thermalLimit,tolerance_ceiling=thermalToleranceCeiling,strikes=c.efficiencyThermalStrikes,output=output},{c.efficiencyStatus})
    end
    return injector,output,c.efficiencyStatus,reasons
  end
  if c.efficiencyPendingExport then
    local delta=math.max(1000,(tonumber(c.efficiencyLastStep) or 0)*.10)
    local gateConfirmed=math.abs(flow-c.efficiencyPendingExport)<=math.max(50000,c.efficiencyPendingExport*.05)
    local responseConfirmed=flow>=(tonumber(c.efficiencyPendingBaseFlow) or 0)+delta or generation>=(tonumber(c.efficiencyPendingBaseGeneration) or 0)+delta
    if gateConfirmed and responseConfirmed then
      c.efficiencyPendingExport=nil;c.efficiencyPendingSince=nil;c.efficiencyStableSince=now
      c.efficiencyThermalCandidateOutput=output
      c.efficiencyThermalSoakUntil=now+math.max(60,c.efficiencyInterval*3)
      c.efficiencyStatus="ELECTRICAL RESPONSE CONFIRMED: beginning thermal soak"
    elseif now-(tonumber(c.efficiencyPendingSince) or now)>=math.max(10,c.efficiencyInterval*2) then
      c.efficiencyPaused=true;c.efficiencyStatus="PAUSED: previous adjustment was not confirmed"
    else
      c.efficiencyStatus="VERIFYING: waiting for the previous output increase to respond"
    end
  end
  local responseUntil=tonumber(c.efficiencyFieldResponseUntil)
  if responseUntil and now>responseUntil then c.efficiencyFieldResponseUntil=nil;responseUntil=nil end
  if c.efficiencyInjectorEnabled and fieldFalling and responseUntil then
    injector=injector+c.efficiencyInjectorStep
    c.efficiencyFieldCommand=injector;c.manualField=injector;c.overdriveField=injector
    c.efficiencyLastInjectorTune=now;c.efficiencyFieldResponseUntil=nil
    fieldSupportStatus="SUPPORTING FIELD: export held; injector +"..fmt(c.efficiencyInjectorStep).." RF/t"
    c.efficiencyStatus=fieldSupportStatus
    guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",injector=injector,output=output},
      {"Injector raised after export increase caused a falling field trend"})
  end
  if c.efficiencyPaused then c.efficiencyFieldCommand=injector;return injector,output,c.efficiencyStatus,reasons end
  if c.efficiencyPendingExport then c.efficiencyFieldCommand=injector;return injector,output,c.efficiencyStatus,reasons end
  if c.efficiencyThermalCandidateOutput then
    local soakUntil=tonumber(c.efficiencyThermalSoakUntil) or now
    local candidateSafe=not fieldBelowFloor and not trendBlocked and not fuelReserveBlocked and not saturationBlocked and
      not deliveryBlocked and (not c.efficiencyTempEnabled or temp<=thermalToleranceCeiling)
    if now>=soakUntil and candidateSafe then
      thermalAccepted=true;c.efficiencyThermalCandidateOutput=nil;c.efficiencyThermalSoakUntil=nil
      c.efficiencyLastStep=0;c.efficiencyThermalStrikes=0;c.efficiencyStableSince=now
      c.efficiencyStatus="THERMALLY VERIFIED: output saved as Overdrive recovery point"
    else
      c.efficiencyOutputCommand=output;c.efficiencyFieldCommand=injector
      if fieldSupportStatus then c.efficiencyStatus=fieldSupportStatus
      elseif now<soakUntil then c.efficiencyStatus="THERMAL SOAK: holding candidate for "..math.ceil(soakUntil-now).."s"
      else c.efficiencyStatus="THERMAL SOAK: waiting for all rules to stabilize" end
      return injector,output,c.efficiencyStatus,reasons
    end
  end
  local allClear=#reasons==0 and not c.efficiencyPendingExport
  if allClear then
    c.efficiencyStableSince=tonumber(c.efficiencyStableSince) or now
    local remaining=c.efficiencyInterval-(now-c.efficiencyStableSince)
    c.efficiencyStatus=remaining>0 and ("HOLDING: all rules true; next increase in "..math.ceil(remaining).."s") or "INCREASING"
    if remaining<=0 then
      local step=math.max(1000,math.floor(math.max(output,100000)*c.efficiencyIncreasePercent/100))
      c.efficiencyLastStep=step;c.efficiencyPendingBaseFlow=flow;c.efficiencyPendingBaseGeneration=generation
      output=output+step;c.efficiencyOutputCommand=output;c.efficiencyPendingExport=output;c.efficiencyPendingSince=now;c.efficiencyStableSince=nil
      c.efficiencyFieldResponseUntil=now+math.max(5,math.min(15,c.efficiencyInterval))
      outputIncreased=true
      c.efficiencyStatus="INCREASED: +"..fmt(step).." RF/t; verifying response"
      guardianRecord("log.guardian_command","info",{mode="manual_efficiency",step=step,output=output},{c.efficiencyStatus})
    end
    if c.efficiencyInjectorEnabled and not outputIncreased and not c.efficiencyFieldResponseUntil and
        field>fieldCeiling and not fieldFalling and not fuelReserveBlocked and
        now-(tonumber(c.efficiencyLastInjectorTune) or 0)>=c.efficiencyInterval then
      injector=math.max(MINIMUM_FIELD_INPUT,injector-c.efficiencyInjectorStep);c.efficiencyLastInjectorTune=now
      guardianRecord("log.guardian_command","info",{mode="manual_efficiency",injector=injector,
        field=field,ceiling=fieldCeiling},{"Injector trimmed only above the configured field ceiling"})
    end
  else
    c.efficiencyStableSince=nil
    c.efficiencyStatus="HOLDING: "..table.concat(reasons,"; ")
    if c.efficiencyInjectorEnabled and field<fieldCeiling and not fieldSupportStatus and
        now-(tonumber(c.efficiencyLastInjectorTune) or 0)>=math.min(10,c.efficiencyInterval) then
      injector=injector+c.efficiencyInjectorStep;c.efficiencyLastInjectorTune=now
      guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",injector=injector},{"Injector raised because field was below the operator threshold"})
    end
    local response=c.efficiencyFailureResponse
    local mayRollback=now-(tonumber(c.efficiencyLastRollback) or 0)>=c.efficiencyInterval
    if mayRollback and response=="STEP BACK" and (tonumber(c.efficiencyLastStep) or 0)>0 then
      output=math.max(0,output-c.efficiencyLastStep);c.efficiencyLastStep=0;c.efficiencyLastRollback=now
      c.efficiencyStatus="STEPPED BACK: "..table.concat(reasons,"; ")
      guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",output=output},{c.efficiencyStatus})
    elseif mayRollback and response=="ROLL BACK" then
      local reduction=math.max(1000,math.floor(output*c.efficiencyRollbackPercent/100))
      output=math.max(0,output-reduction);c.efficiencyLastRollback=now
      c.efficiencyStatus="ROLLING BACK -"..fmt(reduction)..": "..table.concat(reasons,"; ")
      guardianRecord("log.guardian_command","warning",{mode="manual_efficiency",output=output},{c.efficiencyStatus})
    end
  end
  c.efficiencyOutputCommand=output;c.efficiencyFieldCommand=injector
  if fieldSupportStatus then c.efficiencyStatus=fieldSupportStatus end
  if thermalAccepted and temperatureBlocksProbe then
    c.efficiencyStatus="THERMALLY VERIFIED: holding; temperature remains above probe threshold"
  end
  if thermalAccepted then
    c.manualField=injector;c.manualExport=output
    c.overdriveField=injector;c.overdriveExport=output
    guardianRecord("log.guardian_command","info",{mode="manual_efficiency",field=injector,output=output},
      {"Confirmed manual efficiency point saved as Overdrive preset"})
  end
  return injector,output,c.efficiencyStatus,reasons
end

-- AUTO and ASSISTED retain containment. UNRESTRICTED is visibly armed and lets
-- the operator's command stand, while warnings remain live.
local function supervise(b,d,c)
  local r=d.reactor;local status=string.lower(tostring(r.status or "unknown"));local field=pct(r.fieldStrength,r.maxFieldStrength) or 0
  updateMeltdownTrend(r)
  local live=status=="online" or status=="running"
  local containmentRequired=requiresContainment(status)
  local fuel=pct((tonumber(r.maxFuelConversion) or 0)-(tonumber(r.fuelConversion) or 0),r.maxFuelConversion) or 0;local temp=tonumber(r.temperature) or math.huge;local free=c.mode=="UNRESTRICTED"
  local injectorCap=positive(c.injectorBaseline) or 0
  local function closeOutput()
    -- A zero override setpoint is not proof that energy flow stopped. During
    -- the observed failure the gate reported command=0 while passing 5.68M
    -- RF/t. Reassert the override on every sample until measured flow closes.
    return gate(b.output,0,(tonumber(d.outputFlow) or 0)>50000)
  end
  local function shutdownInput()
    if not containmentRequired then return 0 end
    if field<SHUTDOWN_FIELD_EMERGENCY or (tonumber(meltdownTrend.fallingField) or 0)>=2 then return injectorCap end
    local drain=positive(r.fieldDrainRate)
    if not drain then return injectorCap end
    local margin=field>=SHUTDOWN_FIELD_TARGET and 1.05 or field>=75 and 1.15 or 1.25
    return math.min(injectorCap,math.max(MINIMUM_FIELD_INPUT,math.ceil(drain*margin)))
  end
  local function stop(reason,charge,thermalRecovery)
    closeOutput();reactor(b.reactor,"stopReactor")
    if charge then reactor(b.reactor,"chargeReactor") end
    local input=charge and injectorCap or shutdownInput();gate(b.input,input)
    if thermalRecovery then c.safetyRecovery=reason end
    c.message="SAFETY INTERLOCK: "..reason.."; shutdown injector "..fmt(input).." RF/t"
    return true
  end
  if not acquireGates(b,d,c) then
    c.initialRequested=false;c.startActivated=false;c.commissioning=false
    reactor(b.reactor,"stopReactor")
    return
  end
  -- acquireGates may adopt or seed a replacement injector during this very
  -- control pass. Refresh the local value before any safety action; retaining
  -- the pre-acquisition zero would turn a shutdown into loss of containment.
  injectorCap=positive(c.injectorBaseline) or injectorCap
  if not c.refuelMaintenance and fuel<=MINIMUM_FUEL then beginRefuelMaintenance(c,true);save(c) end
  if c.refuelMaintenance then
    gate(b.output,0);c.request="OFF";c.initialRequested=false;c.startActivated=false
    if containmentRequired then
      c.refuelPhase="shutdown";local input=shutdownInput();gate(b.input,input);reactor(b.reactor,"stopReactor")
      c.message="REFUEL MAINTENANCE: controlled shutdown in progress; injector "..fmt(input).." RF/t"
    elseif chargeableStatus(status) then
      c.refuelPhase="awaiting_refuel";gate(b.input,0)
      c.message="SAFE TO REFUEL: replace fuel, then press REFUELING COMPLETE"
    else
      c.refuelPhase="shutdown";gate(b.input,shutdownInput());reactor(b.reactor,"stopReactor")
      c.message="REFUEL MAINTENANCE: waiting for reactor to report fully cold"
    end
    return
  end
  -- A pending start owns every pre-online transition. In particular, STOPPING
  -- may be the tail of an earlier shutdown and WARMING_UP has no containment
  -- yet. Let the shared charge/activate state machine finish before applying
  -- interlocks which are intended for a reactor that has already been live.
  if c.initialRequested and not live and not c.safetyRecovery then
    ensureStarted(b,c,status,"Initial start",injectorCap,r)
    return
  end
  if not free then
    local imminent,warning=imminentMeltdown(r)
    if imminent then return stop(warning,false,true) end
    if c.mode=="AUTO" and live and not c.commissioning and not c.recovery then
      local votes,voteCount=updateAutomaticSafetyVotes(d)
      c.safetyVotes=votes;c.safetyVoteCount=voteCount
      if voteCount>=SAFETY_VOTES_REQUIRED then
        local reason="automatic safety vote "..voteCount.."/"..SAFETY_VOTES_REQUIRED..": "..table.concat(votes,", ")
        if not c.safetyVoteLatched then
          c.safetyVoteLatched=true
          guardianRecord("log.guardian_safety","critical",{
            reason=reason,votes=table.concat(votes,", "),voteCount=voteCount,
            status=status,fieldPercent=field,saturationPercent=pct(r.energySaturation,r.maxEnergySaturation),
            temperature=temp,generation=tonumber(r.generationRate),fieldDrain=tonumber(r.fieldDrainRate),
            injectorCommand=tonumber(d.inputSet),injectorActual=tonumber(d.inputFlow),
            exportCommand=tonumber(d.outputSet),exportActual=tonumber(d.outputFlow),
          },{reason})
        end
        -- A safety trip is a latched stop, never a pause in commissioning.
        -- Requiring a new operator request prevents an unattended restart
        -- immediately after the recovery loop declares the core cool.
        c.commissioning=false;c.initialRequested=false;c.startActivated=false;c.request="OFF"
        c.safetyLockout=true;c.lastSafetyTrip=reason
        return stop(reason,false,true)
      end
      c.safetyVoteLatched=false
    else
      if c.commissioning then automaticSafetyTrend={} end
      c.safetyVotes={};c.safetyVoteCount=0;c.safetyVoteLatched=false
    end
    -- Heat alone is not a reason to cycle a contained Draconic reactor. Close
    -- export, restore the proven containment input, and resume the accepted
    -- demand after the core falls back into the normal lifecycle envelope.
    if thermalHoldRequired(c,temp) then
      -- Thermal hold intercepts the loop before lifecycleTarget runs. Revoke
      -- the current band here too, or a delayed peak leaves the rejected MAX
      -- proof on disk and restores it after every cooldown.
      local fallback=revokeLifecycleBandProof(c,r)
      local recoveryInput=lifecycleFieldTarget(c,r,injectorCap)
      closeOutput();gate(b.input,recoveryInput)
      c.lifecycleApplied=tonumber(c.rated) or c.lifecycleApplied
      c.lifecycleSamples=0;c.lifecycleLastSampleAt=nil;c.lifecycleStartField=nil
      c.remoteApplied=0;c.remotePrimed=false
      c.message="THERMAL GATE HOLD: bad band revoked; fallback "..fmt(fallback).." RF/t, containment "..fmt(recoveryInput).." RF/t"
      return
    end
    if live and (c.fieldRecovery or field<=FIELD_EMERGENCY) then
      c.fieldRecovery=true
      local recoveryInput=emergencyFieldTarget(c,r,injectorCap)
      c.lifecycleFieldApplied=recoveryInput
      closeOutput();gate(b.input,recoveryInput)
      if field>=FIELD_TARGET then
        c.fieldRecovery=false
        c.message="Containment recovery complete; resuming accepted demand"
      else
        c.message="CONTAINMENT RECOVERY: reactor remains online; export closed, field input "..fmt(recoveryInput).." RF/t"
      end
      return
    end
    -- WARMING_UP legitimately reports zero containment before activation has
    -- completed. Applying the live-reactor interlock there creates a loop of
    -- stop -> charge -> activate -> stop. Once the reactor is live (or is
    -- stopping/cooling after being live), containment must still win.
    if containmentRequired and field<=FIELD_EMERGENCY then
      return stop("field below "..FIELD_EMERGENCY.."%",true)
    end
  else
    local imminent,warning=imminentMeltdown(r)
    if imminent then c.message="UNRESTRICTED WARNING: "..warning end
  end
  if c.safetyRecovery then
    closeOutput();gate(b.input,shutdownInput());reactor(b.reactor,"stopReactor")
    if temp<=5000 and not live then
      c.safetyRecovery=nil;c.initialRequested=false;c.startActivated=false
      c.remoteApplied=0;c.remotePrimed=false
      c.request="OFF"
      c.message="SAFETY SHUTDOWN LATCHED: "..tostring(c.lastSafetyTrip or "reactor recovered").."; operator restart required"
    else
      c.message="Thermal recovery: holding shutdown until core is below 5000 C"
    end
    return
  end
  if c.safetyLockout then
    closeOutput();gate(b.input,shutdownInput());reactor(b.reactor,"stopReactor")
    c.request="OFF";c.initialRequested=false;c.startActivated=false;c.commissioning=false
    c.message="SAFETY SHUTDOWN LATCHED: "..tostring(c.lastSafetyTrip or "automatic safety trip").."; operator restart required"
    return
  end
  if status=="charging" then gate(b.input,injectorCap);c.message="Charging containment";return end
  if c.initialRequested then
    if live then c.initialRequested=false;c.startActivated=false;c.message="Initial start complete; reactor is live" end
  end
  -- Explicit unrestricted Manual control owns both gates exactly. Applying it
  -- also dismisses calibration recovery so the recovery loop cannot keep
  -- replacing the operator's export request with zero.
  if c.recovery and free and c.request=="MANUAL" then c.recovery=false end
  if c.recovery then
    -- A calibration that reaches its edge pauses with export closed until the
    -- field has rebuilt. This prevents an old manual request from resuming.
    gate(b.output,0);gate(b.input,injectorCap)
    if calibrationRecoveryComplete(field,temp,d.outputFlow) then
      c.recovery=false
      c.message=tr("guardian.recovery_complete",nil,"Calibration recovery complete; export remains OFF")
    else c.message=tr("guardian.recovery_active",nil,"Calibration recovery: holding export closed until flow stops and containment rebuilds") end
    return
  end
  if c.commissioning then
    if not live then
      c.initialRequested=true
      c.message=tr("guardian.commission_wait",nil,"Automatic commissioning: waiting for reactor to reach ONLINE")
      return
    end
    local trial=math.max(COMMISSION_START_FLOW,tonumber(c.commissionFlow) or COMMISSION_START_FLOW)
    local fieldInput=math.max(injectorCap,positive(c.commissionFieldInput) or injectorCap)
    c.commissionFieldInput=fieldInput
    gate(b.input,fieldInput)
    gate(b.output,trial)
    -- End the trial above the 15% emergency field boundary. Keep the reactor
    -- live in IDLE while export closes and containment rebuilds.
    if field<COMMISSION_FIELD_FLOOR or temp>COMMISSION_TEMP_LIMIT or fuel<=MINIMUM_FUEL then
      gate(b.output,0);gate(b.input,injectorCap);c.commissioning=false;c.initialRequested=false;c.commissionSamples=0;c.commissionShortfallSamples=0;c.commissionSettleSamples=0;c.request="IDLE";c.recovery=true
      c.commissioned=tonumber(c.commissionLastSafe) and c.commissionLastSafe>0 or false;c.rated=c.commissionLastSafe
      c.message=tr("guardian.commission_edge",{ceiling=fmt(c.rated or 0)},"Calibration reached the 17% field edge; output closed. Last verified ceiling {ceiling} RF/t")
      return
    end
    -- The adopted injector value is a safe starting point, not a hard ceiling.
    -- If an export trial settles below the proof band, raise containment input
    -- gradually before deciding whether that output can be sustained.
    if field<COMMISSION_FIELD_TARGET then
      c.commissionSamples=0;c.commissionShortfallSamples=0;c.commissionSettleSamples=0
      c.commissionFieldTuneSamples=(tonumber(c.commissionFieldTuneSamples) or 0)+1
      local drain=positive(r.fieldDrainRate) or 0
      -- This is a derived runaway guard, not a configured operating ceiling:
      -- one trial never needs more than its export or twice the observed drain.
      local fieldLimit=math.max(injectorCap,trial,drain*2)
      if c.commissionFieldTuneSamples>=COMMISSION_FIELD_TUNE_SAMPLES then
        if fieldInput>=fieldLimit then
          gate(b.output,0);c.commissioning=false;c.initialRequested=false;c.request="IDLE";c.recovery=true
          c.commissioned=(tonumber(c.commissionLastSafe) or 0)>0;c.rated=c.commissionLastSafe
          c.message="Calibration complete: containment stabilized below 45% at the trial field-input limit; verified ceiling "..fmt(c.rated or 0).." RF/t"
          return
        end
        fieldInput=math.min(fieldLimit,math.max(fieldInput+COMMISSION_MIN_STEP,math.floor(fieldInput*(1+FIELD_RECOVERY_RATIO))))
        c.commissionFieldInput=fieldInput;c.commissionFieldTuneSamples=0
        gate(b.input,fieldInput)
      end
      c.message=string.format("Raising containment for %s RF/t trial: field %.1f%%, injector %s RF/t (%d/%d)",fmt(trial),field,fmt(fieldInput),c.commissionFieldTuneSamples,COMMISSION_FIELD_TUNE_SAMPLES)
      return
    end
    c.commissionFieldTuneSamples=0
    -- A Flux Gate's reported flow is not a trustworthy measure of reactor
    -- generation on every DE/ATM configuration.  The reactor component is
    -- authoritative: only count a trial as proven when its generation rate
    -- actually follows the requested export.
    local generation=tonumber(r.generationRate) or 0
    local stable=field>=45 and temp<=COMMISSION_TEMP_LIMIT and fuel>MINIMUM_FUEL and generation>=trial*.9
    if generation<trial*.9 then
      c.commissionSamples=0
      c.commissionSettleSamples=(tonumber(c.commissionSettleSamples) or 0)+1
      if c.commissionSettleSamples<COMMISSION_SETTLE_SAMPLES then
        c.commissionShortfallSamples=0
        c.message=tr("guardian.commission_settle",{trial=fmt(trial),generation=fmt(generation),sample=c.commissionSettleSamples,total=COMMISSION_SETTLE_SAMPLES},"Waiting for {trial} RF/t to settle: reactor generation {generation} RF/t ({sample}/{total})")
        return
      end
      c.commissionSamples=0;c.commissionShortfallSamples=(tonumber(c.commissionShortfallSamples) or 0)+1
      if c.commissionShortfallSamples>=COMMISSION_SHORTFALL_SAMPLES then
        gate(b.output,0);c.commissioning=false;c.initialRequested=false;c.request="IDLE";c.recovery=true;c.commissioned=(tonumber(c.commissionLastSafe) or 0)>0;c.rated=c.commissionLastSafe
        c.message=tr("guardian.commission_complete",{ceiling=fmt(c.rated or 0)},"Calibration complete: output path stopped accepting higher export; verified ceiling {ceiling} RF/t")
      else c.message=tr("guardian.commission_testing",{trial=fmt(trial),generation=fmt(generation),sample=c.commissionShortfallSamples,total=COMMISSION_SHORTFALL_SAMPLES},"Testing {trial} RF/t: reactor generation {generation} RF/t ({sample}/{total})") end
      return
    end
    c.commissionSettleSamples=0;c.commissionShortfallSamples=0;c.commissionSamples=stable and (tonumber(c.commissionSamples) or 0)+1 or 0
    if c.commissionSamples>=COMMISSION_SAMPLES then
      c.rated=trial;c.commissionLastSafe=trial;c.injectorBaseline=fieldInput;c.commissionSamples=0;c.commissionSettleSamples=0
      c.commissionFlow=math.max(trial+COMMISSION_MIN_STEP,math.floor(trial*COMMISSION_STEP_RATIO))
      c.message=tr("guardian.commission_proved",{trial=fmt(trial),next=fmt(c.commissionFlow)},"Calibration proved {trial} RF/t; advancing to {next} RF/t")
    else
      c.message=tr("guardian.calibrating",{trial=fmt(trial),sample=c.commissionSamples,total=COMMISSION_SAMPLES},"Calibrating {trial} RF/t: stable sample {sample}/{total}")
    end
    return
  end
  if c.mode=="AUTO" and c.request=="IDLE" then
    if not c.commissioned or not c.rated then gate(b.output,0);gate(b.input,injectorCap);c.message="Automatic idle unavailable until commissioning completes";return end
    if not live then gate(b.output,0);gate(b.input,0);c.message="Automatic idle: core retired; awaiting demand";return end
    -- Begin at the full proven injector limit. lifecycleFieldTarget may trim it
    -- only after generation covers it with margin and the field remains full
    -- and stable/rising; any declining field reverses the tuning.
    local fieldTarget=lifecycleFieldTarget(c,r,injectorCap)
    local ceiling,note=lifecycleTarget(c,r)
    local idleTarget=math.min(ceiling,math.max(MINIMUM_FIELD_INPUT,fieldTarget))
    gate(b.input,fieldTarget);gate(b.output,idleTarget)
    if idleTarget>=fieldTarget then
      c.message="Automatic idle: self-sustaining containment at "..fmt(fieldTarget).." RF/t"
    else
      c.message="Automatic idle: proving breakeven "..fmt(idleTarget).." / "..fmt(fieldTarget).." RF/t"..(note and " - "..note or "")
    end
    return
  end
  if c.mode=="AUTO" and c.request~="REMOTE" then gate(b.input,injectorCap);gate(b.output,0);c.message="Automatic standby: adopted "..fmt(injectorCap).." RF/t injector limit; export closed";return end
  if not c.commissioned or not c.rated then c.message="Control locked: run automatic commissioning first";return end
  -- A remote target is durable mailbox intent, never authority over the
  -- safety system. The Guardian retains it through network loss and clamps it
  -- to the locally proven safe ceiling until a newer request arrives.
  if c.mode=="AUTO" and c.request=="REMOTE" then
    local ceiling=lifecycleCeiling(c,r)
    local note
    local level=FRACTION[tostring(c.remoteLevel or "MAX")] and tostring(c.remoteLevel) or "MAX"
    if level=="MAX" then ceiling,note=lifecycleTarget(c,r) end
    local fieldTarget=lifecycleFieldTarget(c,r,injectorCap)
    local target=math.max(0,ceiling*(FRACTION[level] or 1))
    if target<=0 then
      gate(b.input,fieldTarget);gate(b.output,0)
      c.message="Mainframe standby: export closed"
      return
    end
    if not live then ensureStarted(b,c,status,"Mainframe "..level.." demand",fieldTarget,r);return end
    gate(b.input,fieldTarget)
    local applied=math.max(0,tonumber(c.remoteApplied) or 0)
    if not c.remotePrimed then
      -- Prime inside the same proven lifecycle envelope used everywhere else.
      -- Requiring 90% field and <=7,500 C deadlocks reactors whose safe
      -- zero-export equilibrium naturally settles just outside that box.
      if field>=FIELD_TARGET and not lifecycleUnsafe(field,temp) then c.remotePrimed=true
      else applied=0 end
    end
    if c.remotePrimed then
      if lifecycleUnsafe(field,temp) or field<LIFECYCLE_FIELD_FLOOR then
        applied=math.max(0,math.min(applied-PRESET_RAMP_STEP*2,applied*.85))
      elseif field>=FIELD_TARGET then
        applied=math.min(target,applied+PRESET_RAMP_STEP)
      end
    end
    c.remoteApplied=applied;gate(b.output,applied)
    c.message="Mainframe "..level.." ramp "..fmt(applied).." / "..fmt(target).." RF/t, field "..fmt(fieldTarget)..(note and " - "..note or "")
    return
  end
  -- Manual Gates normally use the operator's exact field/export pair. The
  -- opt-in manual efficiency Guardian instead advances from the live pair
  -- whenever every operator-selected rule remains true for its dwell time.
  if c.request=="MANUAL" or c.request=="OVERDRIVE" then
    local fieldTarget=positive(c.request=="OVERDRIVE" and c.overdriveField or c.manualField) or injectorCap
    local exportTarget=positive(c.request=="OVERDRIVE" and c.overdriveExport or c.manualExport) or 0
    if not live then ensureStarted(b,c,status,"Manual power demand",fieldTarget,r);return end
    if live then
      if free and c.manualEfficiencyEnabled and c.request=="MANUAL" then
        fieldTarget,exportTarget=manualEfficiencyTargets(c,d)
      end
      gate(b.input,fieldTarget)
      local applied=exportTarget
      if c.request=="OVERDRIVE" then
        local previous=tonumber(c.overdriveApplied) or 0
        -- Hold instead of climbing whenever containment is below its normal
        -- operating target; the saved preset is never silently replaced.
        if field>=FIELD_TARGET then previous=math.min(exportTarget,previous+PRESET_RAMP_STEP) end
        c.overdriveApplied=previous;applied=previous
        c.message="Overdrive preset ramp: "..fmt(applied).." / "..fmt(exportTarget).." RF/t"
      else c.message="Manual gates applied: field "..fmt(fieldTarget)..", export "..fmt(exportTarget).." RF/t" end
      if c.manualEfficiencyEnabled and c.request=="MANUAL" then c.message="Manual efficiency Guardian: "..tostring(c.efficiencyStatus) end
      gate(b.output,applied)
      return
    end
  end
  if c.request=="OFF" then gate(b.output,0);reactor(b.reactor,"stopReactor");c.message="Manual OFF: export closed";return end
  if not live then ensureStarted(b,c,status,"Requested "..tostring(c.request).." output",injectorCap,r);return end
  if live then
    local ceiling=lifecycleCeiling(c,r)
    local note
    local fieldTarget=injectorCap
    if c.request=="MAX" and not free then ceiling,note=lifecycleTarget(c,r);fieldTarget=lifecycleFieldTarget(c,r,injectorCap)
    else c.lifecycleApplied=nil;c.lifecycleSamples=0;c.lifecycleStartField=nil;c.lifecycleFieldApplied=nil;c.fieldTuneSamples=0;c.fieldTuneStart=nil end
    local target=ceiling*(FRACTION[c.request] or 0)
    gate(b.input,fieldTarget);gate(b.output,target)
    c.message=(free and "UNRESTRICTED" or "ASSISTED").." "..c.request.." "..fmt(target).." RF/t, field "..fmt(fieldTarget).." RF/t"..(note and " - "..note or "")
  end
end
local function enterAssisted(c,d)
  local status=string.lower(tostring(d and d.reactor and d.reactor.status or "unknown"))
  local live=status=="online" or status=="running"
  c.mode="ASSISTED";c.arm=0;c.startActivated=false;c.manualEfficiencyEnabled=false;resetManualEfficiencyRuntime(c)
  if live then
    -- Assisted is the vestibule to Unrestricted control. Preserve the exact
    -- live gate pair so turning the authorization keys cannot stop a healthy
    -- reactor before the operator reaches manual control.
    c.manualField=positive(d and d.inputSet) or positive(d and d.inputFlow) or c.injectorBaseline
    c.manualExport=positive(d and d.outputSet) or positive(d and d.outputFlow) or 0
    c.liveGatesSelected=true;c.request="MANUAL"
    c.message="Assisted manual enabled: live gates adopted without shutdown"
  else
    c.request="OFF";c.message="Assisted manual enabled: inactive reactor remains OFF"
  end
end
local function draw(t,b,d,page,c,bs)
  local w,h=t.getSize();t.setBackgroundColor(colors.black);t.setTextColor(colors.white);t.clear();text(t,1,1,tr("guardian.title",{version=GUARDIAN_VERSION},"HELIOS // DRACONIC GUARDIAN  "..GUARDIAN_VERSION),colors.yellow)
  local banner=c.mode=="UNRESTRICTED" and tr("guardian.unrestricted",nil,"UNRESTRICTED CONTROL - AUTOMATIC INTERVENTION DISABLED") or c.mode=="ASSISTED" and tr("guardian.assisted",nil,"ASSISTED MANUAL - HARD SAFETY INTERLOCKS ACTIVE") or tr("guardian.automatic",nil,"AUTOMATIC SAFE SUPERVISION")
  if accessibility then banner=accessibility.decorate(banner,c.mode=="UNRESTRICTED" and "critical" or c.mode=="ASSISTED" and "warning" or "healthy",guardianConfig) end
  text(t,1,2,banner,c.mode=="UNRESTRICTED" and colors.red or colors.lime);text(t,1,3,"["..tr("nav.overview",nil,"OVERVIEW").."] ["..tr("nav.raw_data",nil,"RAW DATA").."] ["..tr("nav.setup",nil,"SETUP").."] ["..tr("nav.manual_gates",nil,"MANUAL GATES").."]",colors.cyan)
  text(t,1,4,"[NETWORK] ["..tr("accessibility.title",nil,"ACCESSIBILITY & LANGUAGE").."]",colors.cyan)
  if page=="network" then
    local wired,wireless,opened={},{},0
    for _,name in ipairs(peripheral.getNames()) do
      if hasType(name,"modem") then
        local candidate=peripheral.wrap(name);local ok,isWireless=pcall(function() return candidate.isWireless() end)
        if ok and isWireless then wireless[#wireless+1]=name else wired[#wired+1]=name end
        if rednet.isOpen(name) then opened=opened+1 end
      end
    end
    text(t,1,6,"HELIOS NETWORK",colors.yellow)
    text(t,1,8,"Status: "..(facilityConnected and "CONNECTED" or (facilityNetwork and "WAITING FOR MAINFRAME" or "NETWORK COMPONENTS MISSING")),facilityConnected and colors.lime or colors.orange)
    text(t,1,9,"Site: "..tostring(facilitySiteId),colors.white)
    text(t,1,10,"Network: "..tostring(facilityNetwork and facilityNetwork.networkId() or "UNAVAILABLE"),colors.white)
    text(t,1,11,"Protection: "..(facilityNetwork and facilityNetwork.securityEnabled() and "ENABLED" or "OPEN"),facilityNetwork and facilityNetwork.securityEnabled() and colors.lime or colors.orange)
    text(t,1,13,"Wireless modems: "..(#wireless>0 and table.concat(wireless,", ") or "NONE"),#wireless>0 and colors.lime or colors.red)
    text(t,1,14,"Wired modems: "..(#wired>0 and table.concat(wired,", ") or "NONE"),colors.lightGray)
    text(t,1,15,"Open modem paths: "..opened.." / "..(#wired+#wireless),colors.lightGray)
    bs[#bs+1]=button(t,1,18,"REFRESH NETWORK",colors.cyan,nil,"REFRESH NETWORK")
    text(t,1,21,"Attach a wireless modem to join the Mainframe network.",colors.lightGray)
    text(t,1,22,"Network protection keys remain shared installation settings.",colors.lightGray)
    return
  end
  if page=="accessibility" then
    local uiConfig=type(guardianConfig)=="table" and guardianConfig.ui or {}
    text(t,1,6,tr("accessibility.title",nil,"ACCESSIBILITY & LANGUAGE"),colors.yellow)
    text(t,1,8,tr("accessibility.language",nil,"Language")..": "..string.upper(tostring(uiConfig.language or "en_us")),colors.white)
    text(t,1,9,tr("accessibility.colour_profile",nil,"Colour profile")..": "..string.upper(tostring(uiConfig.accessibilityProfile or "standard"):gsub("_"," ")),colors.cyan)
    text(t,1,10,tr("accessibility.status_symbols",nil,"Status symbols")..": "..tr(uiConfig.statusSymbols==false and "accessibility.disabled" or "accessibility.enabled",nil,uiConfig.statusSymbols==false and "DISABLED" or "ENABLED"),uiConfig.statusSymbols==false and colors.gray or colors.lime)
    bs[#bs+1]=button(t,1,13,tr("accessibility.language_button",nil,"LANGUAGE"),colors.cyan,nil,"LANGUAGE")
    bs[#bs+1]=button(t,18,13,tr("accessibility.colour_button",nil,"COLOUR PROFILE"),colors.cyan,nil,"COLOUR PROFILE")
    bs[#bs+1]=button(t,42,13,tr("accessibility.symbols_button",nil,"STATUS SYMBOLS"),colors.cyan,nil,"STATUS SYMBOLS")
    bs[#bs+1]=button(t,1,16,tr("common.back",nil,"BACK"),colors.lightGray,nil,"BACK")
    text(t,1,19,tr("accessibility.apply_hint",nil,"Changes apply immediately to this computer and the wired monitor."),colors.lightGray)
    return
  end
  if not b.ready then text(t,1,5,"SETUP INVALID",colors.red);for i,v in ipairs(b.reasons) do text(t,1,5+i,"- "..v) end;return end
  if not d then text(t,1,5,"TELEMETRY LOST",colors.red);return end
  local critical,criticalMessage=imminentMeltdown(d.reactor)
  if critical then replaceLine(t,2,criticalMessage,colors.red) end
  if page=="setup" then text(t,1,5,"FIXED GATE TOPOLOGY VALID",colors.lime);text(t,1,7,"Reactor component: "..b.reactor);text(t,1,8,"Export gate (LEFT/RIGHT): "..b.output);text(t,1,9,"Injector field gate (MODEM): "..b.input);text(t,1,10,"Wired modem: "..b.modem);text(t,1,11,"Wired monitor: "..(b.monitor or ((b.monitorCount or 0)>1 and "MULTIPLE - NOT CLAIMED" or "OPTIONAL / NOT FOUND")),(b.monitorCount or 0)>1 and colors.orange or colors.lightGray);text(t,1,13,"Export and containment roles are fixed; Guardian will not infer them.",colors.orange);return end
  if page=="raw" then text(t,1,5,"RAW DRACONIC TELEMETRY",colors.cyan);local ks={};for k in pairs(d.reactor) do ks[#ks+1]=tostring(k) end;sort(ks);for i,k in ipairs(ks) do if i+6<h then text(t,1,i+6,k..": "..tostring(d.reactor[k])) end end;return end
  if page=="efficiency" then
    normalizeManualEfficiency(c)
    text(t,1,5,"MANUAL EFFICIENCY GUARDIAN // unrestricted only",colors.orange)
    if c.mode~="UNRESTRICTED" then text(t,1,7,"Arm Unrestricted control before enabling this governor.",colors.orange);bs[#bs+1]=button(t,1,9,"BACK",colors.lightGray,1);return end
    bs[#bs+1]=button(t,1,7,"ENABLED: "..(c.manualEfficiencyEnabled and "ON" or "OFF"),c.manualEfficiencyEnabled and colors.lime or colors.orange,1,"TOGGLE MANUAL EFFICIENCY")
    bs[#bs+1]=button(t,22,7,"PROFILE: "..c.efficiencyProfile,colors.cyan,1,"CYCLE EFFICIENCY PROFILE")
    local function toggleRow(y,label,enabled,value,minus,plus)
      bs[#bs+1]=button(t,1,y,label..": "..(enabled and "ON" or "OFF"),enabled and colors.lime or colors.lightGray,1,"TOGGLE "..label)
      text(t,27,y,tostring(value),colors.white)
      if minus then bs[#bs+1]=button(t,49,y,"-",colors.cyan,1,minus);bs[#bs+1]=button(t,56,y,"+",colors.cyan,1,plus) end
    end
    text(t,1,9,"-- PROBE CONDITIONS --------------------------------",colors.gray)
    toggleRow(11,"FIELD BAND",c.efficiencyFieldEnabled,string.format("%.0f-%.0f%%",c.efficiencyFieldFloor,c.efficiencyFieldCeiling))
    bs[#bs+1]=button(t,1,13,"FLOOR -",colors.cyan,1,"FIELD FLOOR -");bs[#bs+1]=button(t,10,13,"FLOOR +",colors.cyan,1,"FIELD FLOOR +")
    bs[#bs+1]=button(t,27,13,"CEILING -",colors.cyan,1,"FIELD CEILING -");bs[#bs+1]=button(t,39,13,"CEILING +",colors.cyan,1,"FIELD CEILING +")
    toggleRow(15,"FIELD TREND",c.efficiencyTrendEnabled,"stable or rising")
    toggleRow(17,"TEMPERATURE",c.efficiencyTempEnabled,string.format("max %.0f C",c.efficiencyTempLimit),"TEMP LIMIT -","TEMP LIMIT +")
    local leewayLabels={[.25]="0.25",[.5]="0.5",[1]="1.0",[2]="2.0"}
    text(t,1,19,"THERMAL VARIANCE",colors.lightGray)
    bs[#bs+1]=button(t,27,19,"LEEWAY: "..leewayLabels[c.efficiencyThermalTolerancePercent].."%",colors.cyan,1,"CYCLE THERMAL LEEWAY")
    toggleRow(21,"SATURATION",c.efficiencySaturationEnabled,string.format("floor %.0f%%",c.efficiencySaturationFloor),"SAT FLOOR -","SAT FLOOR +")
    toggleRow(23,"GATE DELIVERY",c.efficiencyDeliveryEnabled,"actual tracks command")
    text(t,1,25,"-- RESPONSE TUNING ---------------------------------",colors.gray)
    toggleRow(27,"AUTO INJECTOR",c.efficiencyInjectorEnabled,"step "..fmt(c.efficiencyInjectorStep),"INJECTOR STEP -","INJECTOR STEP +")
    bs[#bs+1]=button(t,1,29,"INTERVAL: "..tostring(c.efficiencyInterval).."s",colors.cyan,1,"CYCLE EFFICIENCY INTERVAL")
    bs[#bs+1]=button(t,27,29,"INCREASE: "..tostring(c.efficiencyIncreasePercent).."%",colors.cyan,1,"CYCLE EFFICIENCY INCREASE")
    bs[#bs+1]=button(t,1,31,"FAILED CHECK: "..c.efficiencyFailureResponse,colors.orange,1,"CYCLE FAILURE RESPONSE")
    bs[#bs+1]=button(t,36,31,"ROLLBACK: "..tostring(c.efficiencyRollbackPercent).."%",colors.cyan,1,"CYCLE ROLLBACK PERCENT")
    text(t,1,33,"-- RUNTIME -- HARD FLOOR / 5% FUEL RESERVE --------",colors.gray)
    bs[#bs+1]=button(t,1,35,"CLEAR PAUSE",colors.cyan,1,"CLEAR EFFICIENCY PAUSE")
    text(t,1,37,tostring(c.efficiencyStatus or "IDLE"),c.efficiencyPaused and colors.red or colors.lightGray)
    bs[#bs+1]=button(t,1,39,"BACK",colors.lightGray,1)
    return
  end
  if page=="gates" then
    text(t,1,5,"MANUAL GATES // unrestricted only",c.mode=="UNRESTRICTED" and colors.red or colors.orange)
    if c.mode~="UNRESTRICTED" then text(t,1,7,"Arm Unrestricted control before changing either gate manually.",colors.orange);return end
    local r=d.reactor
    local status=string.lower(tostring(r.status or "unknown"))
    local fieldTarget=tonumber(c.manualField) or tonumber(d.inputSet) or 0
    local exportTarget=tonumber(c.manualExport) or tonumber(d.outputSet) or 0
    local exportSet=tonumber(d.outputSet) or 0
    local fieldSet=tonumber(d.inputSet) or 0
    local manualApplied=c.request=="MANUAL" and math.abs(fieldSet-fieldTarget)<1 and math.abs(exportSet-exportTarget)<1
    local exportApplied=manualApplied and (status=="online" or status=="running")
    if c.manualEfficiencyEnabled and c.request=="MANUAL" then
      local governedExport=tonumber(c.efficiencyOutputCommand) or exportTarget
      exportApplied=(status=="online" or status=="running") and
        math.abs((tonumber(d.outputFlow) or 0)-governedExport)<=math.max(50000,math.abs(governedExport)*.05)
      manualApplied=exportApplied
    end
    local liveGatesSelected=c.liveGatesSelected==true and math.abs(fieldTarget-fieldSet)<1 and math.abs(exportTarget-exportSet)<1
    local presetField,presetExport=positive(c.overdriveField),positive(c.overdriveExport)
    local presetSaved=presetField and presetExport and presetField==positive(c.manualField or d.inputSet) and presetExport==positive(exportTarget)
    text(t,1,7,"FIELD GATE (injector): "..fmt(c.manualField or d.inputSet).." RF/t",colors.cyan)
    local twoColumn=w>=78 and h>=27
    if twoColumn then
      local fieldSteps={{"FIELD -1k",1},{"FIELD -10k",9},{"FIELD -100k",18},{"FIELD -1M",28},{"FIELD +1k",1},{"FIELD +10k",9},{"FIELD +100k",18},{"FIELD +1M",28}}
      for index,item in ipairs(fieldSteps) do bs[#bs+1]=button(t,item[2],index<=4 and 9 or 11,string.sub(item[1],7),colors.cyan,1);bs[#bs].label=item[1] end
      text(t,1,14,"EXPORT GATE: "..fmt(exportTarget).." RF/t  "..(exportApplied and "APPLIED" or "PENDING"),exportApplied and colors.lime or colors.orange)
      local exportSteps={{"EXPORT -1k",1},{"EXPORT -10k",9},{"EXPORT -100k",18},{"EXPORT -1M",28},{"EXPORT +1k",1},{"EXPORT +10k",9},{"EXPORT +100k",18},{"EXPORT +1M",28}}
      for index,item in ipairs(exportSteps) do bs[#bs+1]=button(t,item[2],index<=4 and 16 or 18,string.sub(item[1],8),colors.cyan,1);bs[#bs].label=item[1] end
      bs[#bs+1]=button(t,1,20,"USE LIVE GATES",liveGatesSelected and colors.lime or colors.lightGray,1);bs[#bs+1]=button(t,24,20,"APPLY MANUAL",manualApplied and colors.lime or colors.orange,1)
      bs[#bs+1]=button(t,1,21,"MANUAL EFFICIENCY GUARDIAN: "..(c.manualEfficiencyEnabled and "ON" or "OFF"),c.manualEfficiencyEnabled and colors.lime or colors.orange,1,"OPEN EFFICIENCY GUARDIAN")
      bs[#bs+1]=button(t,1,23,"SAVE AS OVERDRIVE PRESET",presetSaved and colors.lime or colors.red,1);bs[#bs+1]=button(t,40,23,"BACK",colors.lightGray,1)
      text(t,1,26,"Overdrive keeps this field setting and ramps only export to the saved target.",colors.lightGray)
    else
      bs[#bs+1]=button(t,1,9,"FIELD -1k",colors.cyan,1);bs[#bs+1]=button(t,16,9,"FIELD -10k",colors.cyan,1);bs[#bs+1]=button(t,33,9,"FIELD -100k",colors.cyan,1);bs[#bs+1]=button(t,51,9,"FIELD -1M",colors.cyan,1)
      bs[#bs+1]=button(t,1,11,"FIELD +1k",colors.cyan,1);bs[#bs+1]=button(t,16,11,"FIELD +10k",colors.cyan,1);bs[#bs+1]=button(t,33,11,"FIELD +100k",colors.cyan,1);bs[#bs+1]=button(t,51,11,"FIELD +1M",colors.cyan,1)
      text(t,1,12,"EXPORT GATE: "..fmt(exportTarget).." RF/t"..(exportApplied and "  APPLIED" or "  PENDING"),exportApplied and colors.lime or colors.orange)
      bs[#bs+1]=button(t,1,14,"EXPORT -1k",colors.cyan,1);bs[#bs+1]=button(t,16,14,"EXPORT -10k",colors.cyan,1);bs[#bs+1]=button(t,33,14,"EXPORT -100k",colors.cyan,1);bs[#bs+1]=button(t,51,14,"EXPORT -1M",colors.cyan,1)
      bs[#bs+1]=button(t,1,16,"EXPORT +1k",colors.cyan,1);bs[#bs+1]=button(t,16,16,"EXPORT +10k",colors.cyan,1);bs[#bs+1]=button(t,33,16,"EXPORT +100k",colors.cyan,1);bs[#bs+1]=button(t,51,16,"EXPORT +1M",colors.cyan,1)
      bs[#bs+1]=button(t,1,19,"USE LIVE GATES",liveGatesSelected and colors.lime or colors.lightGray,1);bs[#bs+1]=button(t,22,19,"APPLY MANUAL",manualApplied and colors.lime or colors.orange,1)
      bs[#bs+1]=button(t,1,20,"MANUAL EFFICIENCY GUARDIAN: "..(c.manualEfficiencyEnabled and "ON" or "OFF"),c.manualEfficiencyEnabled and colors.lime or colors.orange,1,"OPEN EFFICIENCY GUARDIAN")
      bs[#bs+1]=button(t,1,22,"SAVE AS OVERDRIVE PRESET",presetSaved and colors.lime or colors.red,1);bs[#bs+1]=button(t,35,22,"BACK",colors.lightGray,1)
      text(t,1,25,"Overdrive keeps this field setting and ramps only export to the saved target.",colors.lightGray)
    end
    local tx,ty=1,25
    if twoColumn then tx,ty=49,6 end
    local tw=math.max(18,w-tx+1)
    local function liveLine(y,s,color) if y<=h then text(t,tx,y,string.sub(tostring(s),1,tw),color) end end
    liveLine(ty,"LIVE TELEMETRY",colors.cyan)
    liveLine(ty+2,"State: "..tostring(r.status),colors.lime)
    liveLine(ty+3,"Generation: "..fmt(r.generationRate).." RF/t",colors.cyan)
    liveLine(ty+4,"Core temp: "..fmt(r.temperature).." C",colors.orange)
    liveLine(ty+5,"Field strength: "..string.format("%.1f%%",pct(r.fieldStrength,r.maxFieldStrength) or 0))
    liveLine(ty+6,"Field drain: "..fmt(r.fieldDrainRate).." RF/t")
    liveLine(ty+7,"Saturation: "..string.format("%.1f%%",pct(r.energySaturation,r.maxEnergySaturation) or 0))
    liveLine(ty+8,"Fuel conversion: "..string.format("%.1f%%",pct(r.fuelConversion,r.maxFuelConversion) or 0))
    local inputControlled=d.inputOverride==true or c.inputControlVerified==true
    liveLine(ty+10,"Field actual: "..fmt(d.inputFlow).."  command: "..fmt(gateTargets[b.input]),inputControlled and colors.lime or colors.red)
    liveLine(ty+11,"Export actual: "..fmt(d.outputFlow).."  command: "..fmt(gateTargets[b.output]),exportApplied and colors.lime or colors.orange)
    return
  end
  local r=d.reactor;if w<54 or h<25 then text(t,1,5,"Large monitor required for the Guardian console.",colors.orange);text(t,1,7,"State: "..tostring(r.status).."  Temp: "..fmt(r.temperature).." C");text(t,1,8,"Generation: "..fmt(r.generationRate).." RF/t");return end
  -- Match the reactor GUI's composition: two bars, central telemetry, two
  -- bars. Every central line is clipped before the right-hand pair.
  local x,rightSat,rightFuel=18,w-11,w-5
  local centerWidth=math.max(12,rightSat-x-2)
  local function center(y,s,color) text(t,x,y,string.sub(tostring(s),1,centerWidth),color) end
  local function centerWrap(y,s,color,maxLines)
    local remaining=tostring(s or "")
    for line=1,(maxLines or 1) do
      if #remaining<=centerWidth then center(y+line-1,remaining,color);return end
      local chunk=string.sub(remaining,1,centerWidth)
      local split=chunk:match("^.*()%s") or centerWidth
      center(y+line-1,string.sub(remaining,1,split-1),color)
      remaining=string.gsub(string.sub(remaining,split+1),"^%s+","")
    end
  end
  vertical(t,2,5,12,tr("guardian.core",nil,"CORE"),r.temperature,MAX_TEMPERATURE,colors.orange)
  vertical(t,9,5,12,tr("guardian.field",nil,"FIELD"),r.fieldStrength,tonumber(r.maxFieldStrength),colors.red)
  vertical(t,rightSat,5,12,tr("guardian.saturation_short",nil,"SAT"),r.energySaturation,tonumber(r.maxEnergySaturation),colors.blue)
  vertical(t,rightFuel,5,12,tr("common.fuel",nil,"FUEL"),r.fuelConversion,tonumber(r.maxFuelConversion),colors.lime)
  center(5,tr("guardian.reactor_telemetry",nil,"REACTOR TELEMETRY"),colors.cyan);center(7,tr("common.state",nil,"State")..": "..tr("value."..string.lower(tostring(r.status)),nil,tostring(r.status)),colors.lime);center(8,tr("common.generation",nil,"Generation")..": "..fmt(r.generationRate).." RF/t",colors.cyan)
  center(9,tr("common.core_temperature",nil,"Core temperature")..": "..fmt(r.temperature).." C",colors.orange);center(10,tr("common.field_strength",nil,"Containment field strength")..": "..fmt(r.fieldStrength).." / "..fmt(r.maxFieldStrength));center(11,tr("common.saturation",nil,"Energy saturation")..": "..fmt(r.energySaturation).." / "..fmt(r.maxEnergySaturation));center(12,tr("common.fuel_conversion",nil,"Fuel conversion")..": "..fmt(r.fuelConversion).." / "..fmt(r.maxFuelConversion))
  local inputControlled=d.inputOverride==true or c.inputControlVerified==true
  local outputControlled=d.outputOverride==true or c.outputControlVerified==true
  center(14,tr("guardian.gate_control",nil,"GATE CONTROL"),colors.cyan)
  center(15,"Field actual "..fmt(d.inputFlow).."  command "..fmt(gateTargets[b.input]),inputControlled and colors.lime or colors.red)
  center(16,"Export actual "..fmt(d.outputFlow).."  command "..fmt(gateTargets[b.output]),outputControlled and colors.lime or colors.red)
  center(17,tr("guardian.gate_roles",{output=tostring(b.output)},"modem=field; {output}=export"),colors.lightGray);centerWrap(18,tr("common.guardian",nil,"GUARDIAN")..": "..c.message,c.mode=="UNRESTRICTED" and colors.red or colors.lightGray,3)
  local fuelRemaining=pct((tonumber(r.maxFuelConversion) or 0)-(tonumber(r.fuelConversion) or 0),r.maxFuelConversion) or 0
  local y=h-7;if not c.gatesOwned then
    text(t,1,y-2,"GATE CONTROL NOT ACQUIRED - REACTOR START DISABLED",colors.red)
    text(t,1,y-1,"Field control: "..tostring(c.inputControlVerified).."  Export control: "..tostring(c.outputControlVerified),colors.orange)
    if c.gateError then text(t,1,y,"API error: "..tostring(c.gateError),colors.red) end
    bs[#bs+1]=button(t,1,y+3,"SAFE SHUTDOWN",colors.red)
  elseif c.refuelMaintenance then
    text(t,1,y-2,"REFUEL MAINTENANCE LOCK",colors.red)
    if c.refuelPhase=="awaiting_refuel" then
      text(t,1,y-1,"SAFE TO REFUEL - automatic and Mainframe starts are locked",colors.orange)
      bs[#bs+1]=button(t,1,y+1,"REFUELING COMPLETE",colors.lime,nil,"REFUELING COMPLETE")
    else text(t,1,y-1,"Controlled shutdown in progress. Do not service the reactor.",colors.orange) end
  elseif not c.commissioned then
    text(t,1,y-2,"OUTPUT SELECTOR  [OFF] [MIN] [MED] [MAX] [OVERDRIVE]",colors.gray)
    text(t,1,y-1,"LOCKED: calibrate a verified output ceiling against live containment.",colors.orange)
    bs[#bs+1]=button(t,1,y,tr("guardian.auto_commission",nil,"AUTO COMMISSION"),colors.orange,nil,"AUTO COMMISSION")
    text(t,1,y+1,tr("guardian.commission_hint",nil,"Starts at 50k RF/t; rises while the field stays at or above 17%."),colors.lightGray)
    bs[#bs+1]=button(t,1,y+3,tr("guardian.initialize",nil,"INITIALIZE & ACTIVATE"),colors.lime,nil,"INITIALIZE & ACTIVATE")
    bs[#bs+1]=button(t,27,y+3,tr("guardian.safe_shutdown",nil,"SAFE SHUTDOWN"),colors.red,nil,"SAFE SHUTDOWN")
  elseif c.mode=="AUTO" then bs[#bs+1]=button(t,1,y,tr("guardian.enable_assisted",nil,"ENABLE ASSISTED MANUAL"),colors.orange,nil,"ENABLE ASSISTED MANUAL");bs[#bs+1]=button(t,27,y,tr("guardian.recalibrate",nil,"RECALIBRATE CEILING"),colors.orange,nil,"RECALIBRATE CEILING");bs[#bs+1]=button(t,1,y+2,tr("guardian.initialize",nil,"INITIALIZE & ACTIVATE"),colors.lime,nil,"INITIALIZE & ACTIVATE");bs[#bs+1]=button(t,27,y+2,tr("guardian.safe_shutdown",nil,"SAFE SHUTDOWN"),colors.red,nil,"SAFE SHUTDOWN");if fuelRemaining<=REFUEL_OFFER_FUEL then bs[#bs+1]=button(t,1,y+4,"BEGIN REFUEL MAINTENANCE",colors.orange,nil,"BEGIN REFUEL MAINTENANCE") end
  elseif c.mode=="ASSISTED" then
    local px=1;for _,v in ipairs({"OFF","MIN","MED","MAX"}) do local q=button(t,px,y,v,colors.cyan);bs[#bs+1]=q;px=q.x2+2 end;bs[#bs+1]=button(t,px,y,"ARM UNRESTRICTED",colors.red)
    bs[#bs+1]=button(t,1,y+2,"INITIALIZE & ACTIVATE",colors.lime);bs[#bs+1]=button(t,27,y+2,"SAFE SHUTDOWN",colors.red)
    bs[#bs+1]=button(t,1,y+4,"RESTORE AUTOMATIC",colors.lime);bs[#bs+1]=button(t,27,y+4,"RECALIBRATE CEILING",colors.orange)
  else local px=1;for _,v in ipairs({"OFF","MIN","MED","MAX","OVERDRIVE"}) do local q=button(t,px,y,v,colors.red);bs[#bs+1]=q;px=q.x2+2 end;bs[#bs+1]=button(t,1,y+2,"RESTORE AUTOMATIC",colors.lime) end
  if c.arm and c.arm>0 then local labels={"LIFT SAFETY INTERLOCK","DISABLE AUTOMATIC CONTROL","TURN AUTHORIZATION KEY","ARM UNRESTRICTED CONTROL"};text(t,1,h-3,"UNRESTRICTED ARMING "..c.arm.."/4: "..labels[c.arm],colors.red);bs[#bs+1]=button(t,1,h-2,labels[c.arm],colors.red);bs[#bs+1]=button(t,35,h-2,"CANCEL",colors.lightGray) end
end
local function drawComputer(t,d,c)
  local w,h=t.getSize();t.setBackgroundColor(colors.black);t.setTextColor(colors.white);t.clear()
  local function line(y,s,color)
    if y>h then return end
    t.setCursorPos(1,y);t.setTextColor(color or colors.white);t.write(string.sub(tostring(s or ""),1,w))
  end
  line(1,"HELIOS DRACONIC GUARDIAN "..GUARDIAN_VERSION,colors.yellow)
  local modeLine="Mode: "..tostring(c.mode).."  Request: "..tostring(c.request)
  if accessibility then modeLine=accessibility.decorate(modeLine,c.mode=="UNRESTRICTED" and "critical" or "healthy",guardianConfig) end
  line(2,modeLine,c.mode=="UNRESTRICTED" and colors.red or colors.lime)
  if d and d.reactor then
    local r=d.reactor
    local critical,criticalMessage=imminentMeltdown(r)
    if critical then line(3,criticalMessage,colors.red) end
    line(4,"State "..tostring(r.status).."  Gen "..fmt(r.generationRate).." RF/t",colors.cyan)
    line(5,"Core "..fmt(r.temperature).." C  Field "..string.format("%.1f%%",pct(r.fieldStrength,r.maxFieldStrength) or 0),colors.orange)
    line(6,"Saturation "..string.format("%.1f%%",pct(r.energySaturation,r.maxEnergySaturation) or 0).."  Fuel conversion "..string.format("%.1f%%",pct(r.fuelConversion,r.maxFuelConversion) or 0))
    line(7,"Field gate "..fmt(d.inputSet).."  Export gate "..fmt(d.outputSet),colors.lime)
  else line(4,"TELEMETRY LOST",colors.red) end
  line(9,"a start | s stop | c calibrate | r automatic")
  line(10,"m assisted | u arm/confirm unrestricted")
  line(11,"0 OFF | 1 MIN | 2 MED | 3 MAX | 4 OVERDRIVE")
  line(12,"Field: j/J 1k | k/K 10k | f/F 100k | v/V 1M")
  line(13,"Export: n/N 1k | h/H 10k | e/E 100k | x/X 1M")
  line(14,"Lowercase - | uppercase +")
  line(15,"p apply manual | o save Overdrive | q quit")
  line(16,"t accessibility")
  line(17,"Manual field "..fmt(c.manualField or 0).."  export "..fmt(c.manualExport or 0),colors.cyan)
  line(18,"Guardian: "..tostring(c.message),colors.lightGray)
  line(19,"HELIOS link: "..(facilityConnected and "ONLINE" or (facilityNetwork and "WAITING" or "LOCAL ONLY")),facilityConnected and colors.lime or colors.gray)
end
if rawget(_G,"HELIOS_GUARDIAN_TEST") then
  return {lifecycleTarget=lifecycleTarget,lifecycleFieldTarget=lifecycleFieldTarget,lifecycleCeiling=lifecycleCeiling,lifecycleNow=lifecycleNow,
    revokeLifecycleBandProof=revokeLifecycleBandProof,
    lifecycleUnsafe=lifecycleUnsafe,thermalHoldRequired=thermalHoldRequired,emergencyFieldTarget=emergencyFieldTarget,
    beginRefuelMaintenance=beginRefuelMaintenance,resetAfterRefuel=resetAfterRefuel,
    enterAssisted=enterAssisted,setManualEfficiency=setManualEfficiency,manualEfficiencyTargets=manualEfficiencyTargets,
    chargeableStatus=chargeableStatus,requiresContainment=requiresContainment,mailboxHasRemoteDemand=mailboxHasRemoteDemand,
    updateMeltdownTrend=updateMeltdownTrend,imminentMeltdown=imminentMeltdown,
    updateAutomaticSafetyVotes=updateAutomaticSafetyVotes,calibrationRecoveryComplete=calibrationRecoveryComplete,
    ensureStarted=ensureStarted,
    gate=gate,read=read,adoptInjectorBaseline=adoptInjectorBaseline,persistentState=persistentState}
end
local binding,page,controls,buttons=inspect(),"overview",load(),{}
restoreMailbox(controls)
if accessibility and binding and binding.target then accessibility.apply(binding.target,guardianConfig) end
controls.inputControlVerified=false;controls.outputControlVerified=false;controls.gatesOwned=false;controls.telemetryStale=false
local computer=term.current();local target=binding.monitor and peripheral.wrap(binding.monitor) or computer;compactMonitor(target,binding.monitor~=nil)
if fs.exists("/helios/core/boot.lua") and fs.exists("/helios/core/config.lua") then
  local ok,guardianConfig=pcall(function() return dofile("/helios/core/config.lua").load() end)
  if ok then dofile("/helios/core/boot.lua").run(guardianConfig,target) end
end
local function savePresentation()
  if type(guardianConfig)~="table" or not fs.exists("/helios/core/config.lua") then return false end
  local ok,module=pcall(dofile,"/helios/core/config.lua")
  if not ok or type(module)~="table" or type(module.save)~="function" then return false end
  local saved=module.save(guardianConfig)
  if not saved then return false end
  local okLanguage,service=pcall(function() return dofile("/helios/core/i18n.lua").new(guardianConfig) end)
  if okLanguage then language=service end
  if accessibility then accessibility.apply(computer,guardianConfig);if target~=computer then accessibility.apply(target,guardianConfig) end end
  return true
end
local function cycleValue(values,current)
  for index,value in ipairs(values) do if value==current then return values[index%#values+1] end end
  return values[1]
end
local function beginCalibration()
  controls.commissioning=true;controls.commissionFlow=COMMISSION_START_FLOW;controls.commissionSamples=0;controls.commissionShortfallSamples=0;controls.commissionSettleSamples=0;controls.commissionFieldInput=positive(controls.injectorBaseline);controls.commissionFieldTuneSamples=0;controls.commissionLastSafe=nil;controls.recovery=false;controls.commissioned=false;controls.rated=nil;controls.lifecycleCeilings={};controls.currentCycleCeilings={};controls.lifecycleApplied=nil;controls.lifecycleFieldApplied=nil;controls.lifecycleSamples=0;controls.lifecycleBandKey=nil;controls.lastFuelConversion=nil;controls.request="OFF"
  controls.safetyRecovery=nil;controls.safetyLockout=false;controls.lastSafetyTrip=nil
  controls.initialRequested=true;controls.startActivated=false;controls.message="Automatic calibration requested by operator"
end
local function applyEfficiencyProfile(name)
  controls.efficiencyProfile=name
  if name=="PASSIVE" then
    controls.efficiencyFieldFloor=20;controls.efficiencyFieldCeiling=35;controls.efficiencyIncreasePercent=.5;controls.efficiencyInterval=60;controls.efficiencyFailureResponse="STEP BACK";controls.efficiencyRollbackPercent=5;controls.efficiencyInjectorStep=25000
  elseif name=="AGGRESSIVE" then
    controls.efficiencyFieldFloor=10;controls.efficiencyFieldCeiling=20;controls.efficiencyIncreasePercent=2;controls.efficiencyInterval=10;controls.efficiencyFailureResponse="ROLL BACK";controls.efficiencyRollbackPercent=20;controls.efficiencyInjectorStep=100000
  else
    controls.efficiencyProfile="BALANCED";controls.efficiencyFieldFloor=10;controls.efficiencyFieldCeiling=25;controls.efficiencyIncreasePercent=1;controls.efficiencyInterval=30;controls.efficiencyFailureResponse="STEP BACK";controls.efficiencyRollbackPercent=10;controls.efficiencyInjectorStep=50000
  end
  resetManualEfficiencyRuntime(controls,controls.manualEfficiencyEnabled);controls.message="Manual efficiency profile loaded: "..controls.efficiencyProfile
end
local function customizeEfficiency(message)
  controls.efficiencyProfile="CUSTOM";resetManualEfficiencyRuntime(controls,controls.manualEfficiencyEnabled);controls.message=message
end
local function act(choice,d)
  if type(choice)=="string" and ((string.find(choice,"FIELD",1,true)==1 and
      string.find(choice,"FIELD FLOOR",1,true)~=1 and string.find(choice,"FIELD CEILING",1,true)~=1) or
      string.find(choice,"EXPORT",1,true)==1) then
    controls.liveGatesSelected=false
    if controls.manualEfficiencyEnabled then controls.manualEfficiencyEnabled=false;resetManualEfficiencyRuntime(controls) end
  end
  if choice=="REFRESH NETWORK" then
    local opened=facilityNetwork and facilityNetwork.openAll() or 0
    facilityConnected=false;facilityLastWelcome=nil
    facilityCollectorId,facilityCollectorRole,facilityCollectorPriority=nil,nil,-1
    facilityCollectorLeaseUntil=0
    controls.message="Network refreshed: "..tostring(opened).." modem path(s) open; waiting for Mainframe"
  elseif choice=="BEGIN REFUEL MAINTENANCE" and controls.gatesOwned then beginRefuelMaintenance(controls,false);save(controls)
  elseif choice=="REFUELING COMPLETE" and controls.refuelMaintenance and controls.refuelPhase=="awaiting_refuel" then
    local r=d and d.reactor or {};local status=string.lower(tostring(r.status or "unknown"))
    local fuel=pct((tonumber(r.maxFuelConversion) or 0)-(tonumber(r.fuelConversion) or 0),r.maxFuelConversion) or 0
    if (status=="cold" or status=="offline") and fuel>REFUEL_VERIFY_FUEL then resetAfterRefuel(controls);save(controls)
    else controls.message=string.format("REFUEL NOT VERIFIED: reactor must be cold with more than %d%% fuel (now %.1f%%)",REFUEL_VERIFY_FUEL,fuel) end
  elseif choice=="SAFE SHUTDOWN" then
    controls.request="OFF";controls.initialRequested=false;controls.startActivated=false
    controls.commissioning=false;controls.recovery=false
    -- An accepted remote generation mailbox must never be restored after a SCRAM.
    controls.remoteTarget=nil;controls.remoteLevel=nil;controls.remoteApplied=nil;controls.remotePrimed=nil
    controls.message="Operator safe shutdown requested"
    controls.scramPersisted=save(controls)==true
  elseif controls.refuelMaintenance then controls.message="REFUEL MAINTENANCE LOCK: complete physical refueling before other commands"
  elseif (choice=="AUTO COMMISSION" or choice=="RECALIBRATE CEILING") and controls.gatesOwned then beginCalibration()
  elseif choice=="INITIALIZE & ACTIVATE" and controls.gatesOwned then controls.safetyRecovery=nil;controls.safetyLockout=false;controls.lastSafetyTrip=nil;controls.initialRequested=true;controls.startActivated=false;controls.message="Initial start requested by operator"

  elseif choice=="LANGUAGE" and type(guardianConfig)=="table" then
    local available={};local ok,module=pcall(dofile,"/helios/core/i18n.lua")
    if ok and type(module.available)=="function" then for _,pack in ipairs(module.available()) do available[#available+1]=pack.id end end
    if #available==0 then available={"en_us"} end
    guardianConfig.ui=guardianConfig.ui or {};guardianConfig.ui.language=cycleValue(available,guardianConfig.ui.language)
    controls.message=savePresentation() and tr("accessibility.language_changed",nil,"Language changed") or tr("accessibility.language_save_failed",nil,"Could not save language setting")
  elseif choice=="COLOUR PROFILE" and accessibility and type(guardianConfig)=="table" then
    guardianConfig.ui=guardianConfig.ui or {};guardianConfig.ui.accessibilityProfile=cycleValue(accessibility.profiles(),guardianConfig.ui.accessibilityProfile)
    controls.message=savePresentation() and tr("accessibility.colour_changed",nil,"Colour profile changed") or tr("accessibility.colour_save_failed",nil,"Could not save colour profile")
  elseif choice=="STATUS SYMBOLS" and type(guardianConfig)=="table" then
    guardianConfig.ui=guardianConfig.ui or {};guardianConfig.ui.statusSymbols=guardianConfig.ui.statusSymbols==false
    controls.message=savePresentation() and tr("accessibility.symbols_changed",nil,"Status symbols changed") or tr("accessibility.symbols_save_failed",nil,"Could not save status symbols")
  elseif choice=="ENABLE ASSISTED MANUAL" then enterAssisted(controls,d)
  elseif choice=="ARM UNRESTRICTED" then controls.arm=1;controls.message="Unrestricted arming started"
  elseif choice=="CANCEL" then controls.arm=0;controls.message="Unrestricted arming cancelled"
  elseif controls.arm and controls.arm>0 and choice then controls.arm=controls.arm+1;if controls.arm>4 then
    controls.arm=0;controls.mode="UNRESTRICTED";controls.safetyRecovery=nil;controls.safetyLockout=false;controls.lastSafetyTrip=nil;controls.manualEfficiencyEnabled=false;resetManualEfficiencyRuntime(controls)
    local status=string.lower(tostring(d and d.reactor and d.reactor.status or "unknown"))
    local live=status=="online" or status=="running"
    -- Arming manual control must be a bumpless transfer. Adopt both live gate
    -- limits and keep a running core running; an already inactive core remains
    -- OFF until the operator explicitly applies a demand.
    controls.manualField=positive(d and d.inputSet) or positive(d and d.inputFlow) or controls.injectorBaseline
    controls.manualExport=positive(d and d.outputSet) or positive(d and d.outputFlow) or 0
    controls.liveGatesSelected=true;controls.request=live and "MANUAL" or "OFF"
    controls.message=live and "UNRESTRICTED CONTROL ARMED: live gates adopted without shutdown" or "UNRESTRICTED CONTROL ARMED: reactor remains OFF"
  end
  elseif choice=="RESTORE AUTOMATIC" then controls.mode="AUTO";controls.request="OFF";controls.arm=0;controls.manualEfficiencyEnabled=false;resetManualEfficiencyRuntime(controls);controls.message="Automatic safety restored"
  elseif choice=="TOGGLE MANUAL EFFICIENCY" then setManualEfficiency(controls,d,not controls.manualEfficiencyEnabled)
  elseif choice=="CYCLE EFFICIENCY PROFILE" then
    local nextProfile=controls.efficiencyProfile=="PASSIVE" and "BALANCED" or controls.efficiencyProfile=="BALANCED" and "AGGRESSIVE" or "PASSIVE";applyEfficiencyProfile(nextProfile)
  elseif choice=="TOGGLE FIELD" then controls.efficiencyFieldEnabled=not controls.efficiencyFieldEnabled;customizeEfficiency("Field threshold monitoring toggled")
  elseif choice=="TOGGLE FIELD TREND" then controls.efficiencyTrendEnabled=not controls.efficiencyTrendEnabled;customizeEfficiency("Field trend monitoring toggled")
  elseif choice=="TOGGLE TEMPERATURE" then controls.efficiencyTempEnabled=not controls.efficiencyTempEnabled;customizeEfficiency("Temperature monitoring toggled")
  elseif choice=="TOGGLE SATURATION" then controls.efficiencySaturationEnabled=not controls.efficiencySaturationEnabled;customizeEfficiency("Saturation monitoring toggled")
  elseif choice=="TOGGLE GATE DELIVERY" then controls.efficiencyDeliveryEnabled=not controls.efficiencyDeliveryEnabled;customizeEfficiency("Gate delivery monitoring toggled")
  elseif choice=="TOGGLE AUTO INJECTOR" then controls.efficiencyInjectorEnabled=not controls.efficiencyInjectorEnabled;customizeEfficiency("Automatic injector tuning toggled")
  elseif choice=="FIELD FLOOR -" then controls.efficiencyFieldFloor=math.max(5,controls.efficiencyFieldFloor-5);customizeEfficiency("Field floor reduced")
  elseif choice=="FIELD FLOOR +" then controls.efficiencyFieldFloor=math.min(controls.efficiencyFieldCeiling-5,controls.efficiencyFieldFloor+5);customizeEfficiency("Field floor increased")
  elseif choice=="FIELD CEILING -" then controls.efficiencyFieldCeiling=math.max(controls.efficiencyFieldFloor+5,controls.efficiencyFieldCeiling-5);customizeEfficiency("Field ceiling reduced")
  elseif choice=="FIELD CEILING +" then controls.efficiencyFieldCeiling=math.min(99,controls.efficiencyFieldCeiling+5);customizeEfficiency("Field ceiling increased")
  elseif choice=="TEMP LIMIT -" then controls.efficiencyTempLimit=math.max(1000,controls.efficiencyTempLimit-250);customizeEfficiency("Temperature limit reduced")
  elseif choice=="TEMP LIMIT +" then controls.efficiencyTempLimit=controls.efficiencyTempLimit+250;customizeEfficiency("Temperature limit increased")
  elseif choice=="CYCLE THERMAL LEEWAY" then controls.efficiencyThermalTolerancePercent=cycleValue(EFFICIENCY_THERMAL_TOLERANCES,controls.efficiencyThermalTolerancePercent);customizeEfficiency("Thermal variance leeway changed")
  elseif choice=="SAT FLOOR -" then controls.efficiencySaturationFloor=math.max(0,controls.efficiencySaturationFloor-5);customizeEfficiency("Saturation floor reduced")
  elseif choice=="SAT FLOOR +" then controls.efficiencySaturationFloor=math.min(99,controls.efficiencySaturationFloor+5);customizeEfficiency("Saturation floor increased")
  elseif choice=="INJECTOR STEP -" then controls.efficiencyInjectorStep=math.max(1000,controls.efficiencyInjectorStep-25000);customizeEfficiency("Injector tuning step reduced")
  elseif choice=="INJECTOR STEP +" then controls.efficiencyInjectorStep=controls.efficiencyInjectorStep+25000;customizeEfficiency("Injector tuning step increased")
  elseif choice=="CYCLE EFFICIENCY INTERVAL" then controls.efficiencyInterval=cycleValue({10,30,60,120},controls.efficiencyInterval);customizeEfficiency("Evaluation interval changed")
  elseif choice=="CYCLE EFFICIENCY INCREASE" then controls.efficiencyIncreasePercent=cycleValue({.5,1,2,5},controls.efficiencyIncreasePercent);customizeEfficiency("Output increase changed")
  elseif choice=="CYCLE FAILURE RESPONSE" then controls.efficiencyFailureResponse=cycleValue({"HOLD","STEP BACK","ROLL BACK"},controls.efficiencyFailureResponse);customizeEfficiency("Failed-check response changed")
  elseif choice=="CYCLE ROLLBACK PERCENT" then controls.efficiencyRollbackPercent=cycleValue({5,10,20,30},controls.efficiencyRollbackPercent);customizeEfficiency("Rollback percentage changed")
  elseif choice=="CLEAR EFFICIENCY PAUSE" then resetManualEfficiencyRuntime(controls,true);controls.message="Manual efficiency pause cleared; rules must settle again"
  elseif choice=="USE LIVE GATES" then controls.manualField=positive(d.inputSet) or positive(d.inputFlow) or controls.injectorBaseline;controls.manualExport=positive(d.outputSet) or positive(d.outputFlow) or 0;controls.liveGatesSelected=true;controls.message="Copied live gate limits into manual controls"
  elseif choice=="FIELD -1k" then controls.manualField=math.max(0,(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)-MANUAL_GATE_FINE_STEP)
  elseif choice=="FIELD +1k" then controls.manualField=(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)+MANUAL_GATE_FINE_STEP
  elseif choice=="FIELD -10k" then controls.manualField=math.max(0,(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)-MANUAL_GATE_SMALL_STEP)
  elseif choice=="FIELD +10k" then controls.manualField=(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)+MANUAL_GATE_SMALL_STEP
  elseif choice=="FIELD -100k" then controls.manualField=math.max(0,(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)-MANUAL_GATE_STEP)
  elseif choice=="FIELD +100k" then controls.manualField=(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)+MANUAL_GATE_STEP
  elseif choice=="FIELD -1M" then controls.manualField=math.max(0,(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)-MANUAL_GATE_LARGE_STEP)
  elseif choice=="FIELD +1M" then controls.manualField=(tonumber(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline or 0)+MANUAL_GATE_LARGE_STEP
  elseif choice=="EXPORT -1k" then controls.manualExport=math.max(0,(tonumber(controls.manualExport) or positive(d.outputSet) or 0)-MANUAL_GATE_FINE_STEP)
  elseif choice=="EXPORT +1k" then controls.manualExport=(tonumber(controls.manualExport) or positive(d.outputSet) or 0)+MANUAL_GATE_FINE_STEP
  elseif choice=="EXPORT -10k" then controls.manualExport=math.max(0,(tonumber(controls.manualExport) or positive(d.outputSet) or 0)-MANUAL_GATE_SMALL_STEP)
  elseif choice=="EXPORT +10k" then controls.manualExport=(tonumber(controls.manualExport) or positive(d.outputSet) or 0)+MANUAL_GATE_SMALL_STEP
  elseif choice=="EXPORT -100k" then controls.manualExport=math.max(0,(tonumber(controls.manualExport) or positive(d.outputSet) or 0)-MANUAL_GATE_STEP)
  elseif choice=="EXPORT +100k" then controls.manualExport=(tonumber(controls.manualExport) or positive(d.outputSet) or 0)+MANUAL_GATE_STEP
  elseif choice=="EXPORT -1M" then controls.manualExport=math.max(0,(tonumber(controls.manualExport) or positive(d.outputSet) or 0)-MANUAL_GATE_LARGE_STEP)
  elseif choice=="EXPORT +1M" then controls.manualExport=(tonumber(controls.manualExport) or positive(d.outputSet) or 0)+MANUAL_GATE_LARGE_STEP
  elseif choice=="APPLY MANUAL" then controls.request="MANUAL";controls.recovery=false;controls.overdriveApplied=0;controls.startActivated=false;controls.message="Manual gate pair applied; calibration recovery dismissed"
  elseif choice=="SAVE AS OVERDRIVE PRESET" then
    local field=positive(controls.manualField) or positive(d.inputSet) or controls.injectorBaseline
    local export=positive(controls.manualExport) or positive(d.outputSet)
    if field and export then controls.overdriveField=field;controls.overdriveExport=export;controls.message="Overdrive preset saved: field "..fmt(field)..", export "..fmt(export).." RF/t" else controls.message="Preset not saved: set positive field and export limits first" end
  elseif choice=="OVERDRIVE" then
    if positive(controls.overdriveField) and positive(controls.overdriveExport) then controls.request="OVERDRIVE";controls.overdriveApplied=0;controls.startActivated=false;controls.message="Saved Overdrive preset requested" else controls.message="No saved Overdrive preset: configure Manual Gates first" end
  elseif FRACTION[choice] then controls.request=choice;controls.startActivated=false;controls.message="Output request: "..choice end
end
local function keyboardChoice(ch)
  local commands={a="INITIALIZE & ACTIVATE",s="SAFE SHUTDOWN",c="RECALIBRATE CEILING",r="RESTORE AUTOMATIC",m="ENABLE ASSISTED MANUAL",["0"]="OFF",["1"]="MIN",["2"]="MED",["3"]="MAX",["4"]="OVERDRIVE",j="FIELD -1k",J="FIELD +1k",k="FIELD -10k",K="FIELD +10k",f="FIELD -100k",F="FIELD +100k",v="FIELD -1M",V="FIELD +1M",n="EXPORT -1k",N="EXPORT +1k",h="EXPORT -10k",H="EXPORT +10k",e="EXPORT -100k",E="EXPORT +100k",x="EXPORT -1M",X="EXPORT +1M",p="APPLY MANUAL",o="SAVE AS OVERDRIVE PRESET"}
  local manualKey={j=true,J=true,k=true,K=true,f=true,F=true,v=true,V=true,n=true,N=true,h=true,H=true,e=true,E=true,x=true,X=true,p=true,o=true,["4"]=true}
  if manualKey[ch] and controls.mode~="UNRESTRICTED" then controls.message="Keyboard manual gates require Unrestricted mode";return nil end
  if ch=="u" then return (controls.arm or 0)>0 and "KEYBOARD CONFIRM" or "ARM UNRESTRICTED" end
  return commands[ch]
end
local data=binding.ready and read(binding) or nil
local function redraw()
  buttons={}
  if target~=computer then draw(target,binding,data,page,controls,buttons) end
  drawComputer(computer,data,controls)
end
local DRAW_EVENT="guardian_redraw"
local actions={}
local function requestDraw() os.queueEvent(DRAW_EVENT) end
local function enqueue(choice)
  if not choice then return end
  if choice=="SAFE SHUTDOWN" then actions={choice} else actions[#actions+1]=choice end
  controls.message="Command queued: "..tostring(choice)
  guardianRecord("log.guardian_command",choice=="SAFE SHUTDOWN" and "warning" or "info",nil,
    {tostring(choice)})
  requestDraw()
end
local function inputWorker()
  while true do
    local e,a,b,c=os.pullEvent()
    if e=="char" then
      if a=="t" then page="accessibility";requestDraw() end
      if a=="q" then
        enqueue("SAFE SHUTDOWN")
        controls.message="Quit requested: applying fail-safe hold"
        return
      end
      enqueue(keyboardChoice(a))
    elseif e=="key" then
      if a==keys.q then
        enqueue("SAFE SHUTDOWN")
        controls.message="Quit requested: applying fail-safe hold"
        return
      end
      if a==keys.one then page="overview" elseif a==keys.two then page="raw" elseif a==keys.three then page="setup" elseif a==keys.four then page="gates" elseif keys.five and a==keys.five then page="accessibility" end
      requestDraw()
    elseif e=="monitor_touch" and binding.monitor and a==binding.monitor then
      if c==3 then page=b<=10 and "overview" or b<=21 and "raw" or b<=29 and "setup" or "gates";requestDraw()
      elseif c==4 then page=b<=10 and "network" or "accessibility";requestDraw()
      else
        local choice=hit(buttons,b,c)
        if choice=="OPEN EFFICIENCY GUARDIAN" then page="efficiency";requestDraw()
        elseif choice=="BACK" then page=page=="efficiency" and "gates" or "overview";requestDraw()
        else enqueue(choice) end
      end
    elseif e=="peripheral" or e=="peripheral_detach" then
      if facilityNetwork then facilityNetwork.openAll() end
      binding=inspect()
      target=binding.monitor and peripheral.wrap(binding.monitor) or computer
      compactMonitor(target,binding.monitor~=nil)
      if accessibility then accessibility.apply(computer,guardianConfig);if target~=computer then accessibility.apply(target,guardianConfig) end end
      gateApplied={};gateCommands={};gateTargets={};reactorCommands={}
      controls.inputControlVerified=false;controls.outputControlVerified=false;controls.gatesOwned=false
      data=nil
      if binding.ready then
        controls.message="Hardware change detected: reacquiring reactor and gate control"
      else
        controls.message="HARDWARE WAIT: "..table.concat(binding.reasons or {"required device unavailable"},"; ")
      end
      requestDraw()
    end
  end
end
local function controlWorker()
  local timer=os.startTimer(.2)
  local ticks=0
  local lastTelemetry=os.clock()
  local lastLoggedState
  while true do
    local e,id=os.pullEvent("timer")
    if id==timer then
      local safeHandled=false
      if actions[1]=="SAFE SHUTDOWN" then
        actions={};safeHandled=true;act("SAFE SHUTDOWN",data or {})
        if binding.ready then gate(binding.output,0);reactor(binding.reactor,"stopReactor") end
      end
      local nextData,readError
      if binding.ready then nextData,readError=read(binding) end
      if nextData then
        data=nextData;lastTelemetry=os.clock();controls.telemetryStale=false;controls.telemetryAge=0
        if not controls.gatesOwned then acquireGates(binding,data,controls) end
        if not safeHandled then while #actions>0 do act(table.remove(actions,1),data) end end
        supervise(binding,data,controls)
        local reactorState=tostring(data.reactor and data.reactor.status or "unknown")
        local stateSignature=table.concat({reactorState,tostring(controls.mode),tostring(controls.request)},":")
        if stateSignature~=lastLoggedState then
          guardianRecord("log.guardian_local_state","info",{
            state_key="value."..reactorState:lower():gsub("[^%w]+","_"),mode=controls.mode,request=controls.request})
          lastLoggedState=stateSignature
        end
      else
        controls.telemetryAge=os.clock()-lastTelemetry
        controls.telemetryStale=controls.telemetryAge>=2
        if controls.telemetryStale and binding.ready then
          gate(binding.output,0);reactor(binding.reactor,"stopReactor")
          controls.message="TELEMETRY STALE: export closed, reactor stop requested"
          if lastLoggedState~="telemetry_stale" then
            guardianRecord("log.guardian_safety","critical",{reason="telemetry_stale"},{controls.message})
            lastLoggedState="telemetry_stale"
          end
        elseif readError then controls.message="Telemetry retry: "..tostring(readError) end
      end
      ticks=ticks+1
      if ticks%2==0 then requestDraw() end
      -- Durable settings do not need a disk rotation every control second.
      -- Five-second checkpoints reduce filesystem churn while explicit safety,
      -- maintenance, and mailbox transitions still save immediately.
      if ticks>=25 then ticks=0;save(controls) end
      timer=os.startTimer(.2)
    end
  end
end
local function displayWorker()
  redraw()
  while true do os.pullEvent(DRAW_EVENT);redraw() end
end
local function facilityWorker()
  if not facilityNetwork or not facilityProtocol or not facilityIdentity then
    while true do os.pullEvent("guardian_network_disabled") end
  end
  local function send(kind,payload,target)
    facilitySequence=facilitySequence+1
    local message=facilityProtocol.make(kind,facilityIdentity,facilitySequence,payload,facilityNetwork.now())
    if not message then return end
    if target then facilityNetwork.sendOn(facilityProtocol.rednetProtocol,target,message)
    else facilityNetwork.broadcastOn(facilityProtocol.rednetProtocol,message) end
  end
  local function snapshot()
    local r=data and data.reactor or {}
    local imminent,alarmMessage=imminentMeltdown(r)
    return {
      siteId=facilitySiteId,facilityType="draconic_reactor",state=tostring(r.status or "unknown"),
      generationRate=tonumber(r.generationRate),temperature=tonumber(r.temperature),
      fieldStrength=tonumber(r.fieldStrength),maxFieldStrength=tonumber(r.maxFieldStrength),
      fieldDrainRate=tonumber(r.fieldDrainRate),
      energySaturation=tonumber(r.energySaturation),maxEnergySaturation=tonumber(r.maxEnergySaturation),
      fuelConversion=tonumber(r.fuelConversion),maxFuelConversion=tonumber(r.maxFuelConversion),
      fieldGate=tonumber(data and data.inputSet),exportGate=tonumber(data and data.outputSet),
      fieldInput=tonumber(data and data.inputFlow),exportFlow=tonumber(data and data.outputFlow),
      mode=controls.mode,request=controls.request,commissioned=controls.commissioned==true,
      scramPersisted=controls.scramPersisted==true,
      manualEfficiencyEnabled=controls.manualEfficiencyEnabled==true,
      manualEfficiencyStatus=controls.efficiencyStatus,manualEfficiencyProfile=controls.efficiencyProfile,
      maintenanceMode=controls.refuelMaintenance==true,maintenanceType=controls.refuelMaintenance and "refuel" or nil,
      maintenancePhase=controls.refuelPhase,
      safetyVoteCount=tonumber(controls.safetyVoteCount) or 0,
      safetyVotes=type(controls.safetyVotes)=="table" and table.concat(controls.safetyVotes,", ") or nil,
      ratedOutput=tonumber(controls.rated),remoteTarget=tonumber(controls.remoteTarget),remoteLevel=controls.remoteLevel,
      lastAppliedCommandRevision=tonumber(controls.lastAppliedCommandRevision),
      lastCommandStatus=controls.lastCommandStatus,localAuthority=true,remoteCommands=true,
      guardianMessage=tostring(controls.message or ""),telemetryStale=controls.telemetryStale==true,
      alarmLevel=imminent and 3 or (controls.refuelMaintenance and 1 or nil),
      alarmCode=imminent and "draconic_meltdown_imminent" or (controls.refuelMaintenance and "draconic_refuel_maintenance" or nil),
      alarmMessage=imminent and alarmMessage or (controls.refuelMaintenance and tostring(controls.message) or nil),
    }
  end
  local function hello(target)
    send("hello",{siteId=facilitySiteId,facilityType="draconic_reactor",capabilities={"telemetry","heartbeat","local_guardian","remote_dispatch","ui_profile"},uiProfile="draconic_guardian",remoteCommands=true},target)
  end
  local function releaseCollector()
    facilityCollectorId,facilityCollectorRole,facilityCollectorPriority=nil,nil,-1
    facilityCollectorLeaseUntil=0;facilityConnected=false;facilityLastWelcome=nil
    requestDraw()
  end
  hello()
  local heartbeat=os.startTimer(1)
  local helloTimer=os.startTimer(5)
  while true do
    local event,a,b,c=os.pullEvent()
    if event=="timer" and a==heartbeat then
      local now=facilityNetwork.now()
      if facilityCollectorId and now>=facilityCollectorLeaseUntil then
        releaseCollector()
      end
      -- Broadcast read-only telemetry so Mainframes coming back from an
      -- upgrade immediately refresh their cached registration. Only the
      -- elected collector acknowledges it or gains emergency-command status.
      send("telemetry",snapshot())
      heartbeat=os.startTimer(1)
    elseif event=="timer" and a==helloTimer then
      hello()
      helloTimer=os.startTimer(5)
    elseif event=="rednet_message" and c==facilityProtocol.rednetProtocol then
      local accepted,message=false,nil
      if facilityNetwork.accept(c,b) then accepted,message=facilityProtocol.acceptSequence(facilityTracker,b) end
      if not accepted then message=nil end
      if message and message.payload.siteId==facilitySiteId then
        local role=message.source.role
        local priority=tonumber(message.payload.collectorPriority) or (role=="overseer" and 100 or 50)
        local lease=math.max(2,math.min(30,tonumber(message.payload.leaseSeconds) or 5))
        if message.kind=="collector_presence" and (role=="mainframe" or role=="overseer") then
          if a==facilityCollectorId then
            facilityCollectorLeaseUntil=facilityNetwork.now()+lease
          elseif not facilityCollectorId or priority>facilityCollectorPriority then hello(a) end
        elseif message.kind=="welcome" and (role=="mainframe" or role=="overseer") and
               (not facilityCollectorId or a==facilityCollectorId or priority>facilityCollectorPriority) then
          facilityCollectorId,facilityCollectorRole,facilityCollectorPriority=a,role,priority
          facilityCollectorLeaseUntil=facilityNetwork.now()+lease
          facilityConnected=true;facilityLastWelcome=facilityNetwork.now();requestDraw()
        elseif message.kind=="acknowledgement" and a==facilityCollectorId then
          facilityCollectorLeaseUntil=facilityNetwork.now()+lease
          facilityConnected=true;facilityLastWelcome=facilityNetwork.now()
        elseif message.kind=="control_command" and a==facilityCollectorId and
               (role=="mainframe" or role=="overseer") and
               message.payload.targetNodeId==facilityIdentity.nodeId then
          local action=tostring(message.payload.action or "")
          local revision=tonumber(message.payload.commandRevision)
          local accepted,detail=false
          if not revision then
            detail="Missing command revision"
          elseif revision==tonumber(controls.lastAppliedCommandRevision) then
            accepted=controls.lastCommandStatus=="accepted"
            detail=controls.lastCommandDetail
          elseif tonumber(controls.lastAppliedCommandRevision) and
                 revision<tonumber(controls.lastAppliedCommandRevision) then
            detail="Stale command revision"
          elseif controls.refuelMaintenance then
            detail="Guardian is locked for refuel maintenance ("..tostring(controls.refuelPhase or "shutdown")..")"
          elseif controls.mode~="AUTO" then
            detail="Guardian is not in automatic mode"
          elseif controls.commissioned~=true or not positive(controls.rated) then
            detail="Guardian has no commissioned output ceiling"
          elseif action=="idle" or action=="standby" then
            controls.request="IDLE";controls.remoteTarget=nil;controls.remoteLevel=nil
            controls.initialRequested=false;controls.startActivated=false;controls.remoteApplied=nil;controls.remotePrimed=nil
            controls.message="Mainframe requested idle; sustaining containment"
            accepted=true
          elseif action=="generate" then
            local level=string.upper(tostring(message.payload.level or ""))
            if not FRACTION[level] or level=="OFF" then detail="Generation level must be MIN, MED, or MAX"
            else
              if controls.remoteLevel~=level or controls.request~="REMOTE" then
                controls.remoteApplied=0;controls.remotePrimed=false
              end
              controls.remoteLevel=level;controls.remoteTarget=positive(controls.rated)*(FRACTION[level] or 1)
              controls.request="REMOTE"
              controls.message="Mainframe requested "..level.." generation"
              accepted=true
            end
          else detail="Unsupported control action" end
          if revision and (not tonumber(controls.lastAppliedCommandRevision) or
             revision>=tonumber(controls.lastAppliedCommandRevision)) then
            controls.lastAppliedCommandRevision=revision
            controls.lastCommandStatus=accepted and "accepted" or "rejected"
            controls.lastCommandDetail=detail
            save(controls)
          end
          send("status",{
            siteId=facilitySiteId,commandMessageId=message.messageId,
            commandRevision=revision,
            action=action,status=accepted and "accepted" or "rejected",
            detail=detail,target=tonumber(controls.remoteTarget),
          },a)
          requestDraw()
        elseif message.kind=="emergency_command" and a==facilityCollectorId and
               (role=="mainframe" or role=="overseer") and
               message.payload.targetNodeId==facilityIdentity.nodeId and
               message.payload.action=="scram" then
          actions={"SAFE SHUTDOWN"}
          controls.request="OFF";controls.initialRequested=false;controls.startActivated=false
          controls.commissioning=false;controls.recovery=false
          controls.remoteTarget=nil;controls.remoteLevel=nil;controls.remoteApplied=nil;controls.remotePrimed=nil
          controls.message="REMOTE SCRAM REQUEST ACCEPTED FROM "..string.upper(role)
          controls.scramPersisted=save(controls)==true
          send("status",{
            siteId=facilitySiteId,commandMessageId=message.messageId,
            action="scram",status="accepted",
          },a)
          requestDraw()
        end
      end
    elseif event=="peripheral" or event=="peripheral_detach" then facilityNetwork.openAll() end
  end
end
local function profilerWorker()
  local modemName,modem
  local names=peripheral.getNames();sort(names)
  for _,name in ipairs(names) do
    local candidate=peripheral.wrap(name)
    if candidate and type(candidate.isWireless)=="function" then
      local ok,wireless=pcall(candidate.isWireless)
      if ok and wireless then modemName,modem=name,candidate;break end
    end
  end
  if not modem then while true do os.pullEvent("guardian_profiler_wireless_disabled") end end
  modem.open(PROFILER_REQUEST_CHANNEL)
  local profilerSecurity
  if fs.exists("/helios/core/network_security.lua") then
    local ok,loaded=pcall(dofile,"/helios/core/network_security.lua");if ok then profilerSecurity=loaded end
  end
  local profilerId,leaseUntil
  local timer=os.startTimer(1)
  local function snapshot()
    local r=data and data.reactor or {}
    local imminent,alarmMessage=imminentMeltdown(r)
    return {
      state=tostring(r.status or "unknown"),generationRate=tonumber(r.generationRate),
      temperature=tonumber(r.temperature),fieldStrength=tonumber(r.fieldStrength),
      maxFieldStrength=tonumber(r.maxFieldStrength),fieldDrainRate=tonumber(r.fieldDrainRate),
      energySaturation=tonumber(r.energySaturation),maxEnergySaturation=tonumber(r.maxEnergySaturation),
      fuelConversion=tonumber(r.fuelConversion),maxFuelConversion=tonumber(r.maxFuelConversion),
      fieldInput=tonumber(data and data.inputFlow),fieldGate=tonumber(data and data.inputSet),
      exportFlow=tonumber(data and data.outputFlow),exportGate=tonumber(data and data.outputSet),
      mode=controls.mode,request=controls.request,commissioned=controls.commissioned==true,
      scramPersisted=controls.scramPersisted==true,
      manualEfficiencyEnabled=controls.manualEfficiencyEnabled==true,
      manualEfficiencyStatus=controls.efficiencyStatus,manualEfficiencyProfile=controls.efficiencyProfile,
      ratedOutput=tonumber(controls.rated),guardianMessage=tostring(controls.message or ""),
      telemetryStale=controls.telemetryStale==true,alarmLevel=imminent and 3 or nil,
      alarmMessage=alarmMessage,
    }
  end
  while true do
    local event,a,channel,replyChannel,message=os.pullEvent()
    if event=="modem_message" and a==modemName and channel==PROFILER_REQUEST_CHANNEL and
       type(message)=="table" and message.heliosProfiler==true and message.version==1 and
       message.kind=="subscribe" and tonumber(message.targetGuardianId)==os.getComputerID() and
       tonumber(message.profilerId) and
       (not profilerSecurity or profilerSecurity.verify(message,guardianConfig,"helios.profiler.v1")) then
      profilerId=tonumber(message.profilerId);leaseUntil=os.epoch("utc")/1000+10
    elseif event=="timer" and a==timer then
      local now=os.epoch("utc")/1000
      if profilerId and leaseUntil and now<leaseUntil then
        local outgoing={
          heliosProfiler=true,version=1,kind="telemetry",guardianId=os.getComputerID(),
          guardianVersion=GUARDIAN_VERSION,targetProfilerId=profilerId,sentAt=now,payload=snapshot(),
        }
        if profilerSecurity then outgoing=profilerSecurity.sign(outgoing,guardianConfig,"helios.profiler.v1") end
        if outgoing then modem.transmit(PROFILER_TELEMETRY_CHANNEL,PROFILER_REQUEST_CHANNEL,outgoing) end
      elseif leaseUntil and now>=leaseUntil then profilerId,leaseUntil=nil,nil end
      timer=os.startTimer(1)
    elseif event=="peripheral_detach" and a==modemName then
      -- Losing this optional read-only link must never stop the Guardian.
      while true do os.pullEvent("guardian_profiler_wireless_disabled") end
    end
  end
end

-- A Draconic reactor must never lose its local control loop because an
-- optional display or network service returned or raised an error. Restart
-- those services independently while the control worker keeps containment.
local function resilient(name,worker)
  return function()
    while true do
      local ok,reason=pcall(worker)
      if not ok and tostring(reason):find("Terminated",1,true) then error(reason,0) end
      controls.message=string.upper(name).." service restarted: "..tostring(reason or "unexpected return")
      local retry=os.startTimer(1)
      repeat local event,id=os.pullEvent();if event=="timer" and id==retry then break end until false
    end
  end
end

local function emergencyHold(reason)
  if not binding or not binding.ready then return end
  local current=read(binding)
  if current then
    data=current
    acquireGates(binding,current,controls)
  end
  gate(binding.output,0)
  gate(binding.input,positive(controls.injectorBaseline) or
    positive(current and current.inputSet) or positive(current and current.inputFlow) or 0)
  reactor(binding.reactor,"stopReactor")
  controls.request="OFF";controls.initialRequested=false;controls.startActivated=false
  controls.commissioning=false;controls.recovery=false
  controls.message="FAIL-SAFE HOLD: "..tostring(reason or "Guardian restart")
  guardianRecord("log.guardian_safety","critical",{reason=tostring(reason or "Guardian restart")},{controls.message})
  save(controls)
end

local function handoffHold(reason)
  if not binding or not binding.ready then return end
  local current=read(binding)
  if current then data=current;acquireGates(binding,current,controls) end
  -- An update/reboot is a controller handoff, not a reactor emergency. Keep
  -- the live core and accepted mailbox demand intact while making export safe
  -- until the replacement process takes over.
  gate(binding.output,0)
  gate(binding.input,math.max(positive(controls.lifecycleFieldApplied) or 0,
    positive(controls.injectorBaseline) or 0,
    positive(current and current.inputSet) or 0,
    positive(current and current.inputFlow) or 0))
  controls.message="CONTROLLER HANDOFF: export closed; reactor remains online"
  save(controls)
end

-- On a world/server reload, synchronously close export and retain containment
-- before workers start. Do not stop a healthy live reactor merely because its
-- controller process is being replaced.
if binding.ready and data then
  local reactorStatus=string.lower(tostring(data.reactor and data.reactor.status or "unknown"))
  if reactorStatus=="online" or reactorStatus=="running" or reactorStatus=="stopping" or reactorStatus=="cooling" then
    handoffHold("startup/reload controller handoff")
  end
end

local ok,reason=pcall(parallel.waitForAny,
  resilient("input",inputWorker),controlWorker,resilient("display",displayWorker),
  resilient("facility network",facilityWorker),resilient("profiler",profilerWorker))
if not ok and tostring(reason):find("Terminated",1,true) then
  handoffHold("Guardian update/reboot")
else
  emergencyHold(ok and "Guardian control loop stopped" or reason)
end
if not ok then error(reason,0) end
