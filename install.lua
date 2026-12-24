-- HELIOS modular bootstrap installer
-- Downloads only the Core, role, and optional packages selected for this computer.

local VERSION = "1.6.0-alpha.63"
local REPOSITORY = "ssj8vegetrunks/HELIOS"
local argument = (...)
local runtimeOnly = argument == "runtime"
-- Isolated compatibility test branch; switch back before a public-alpha merge.
local branch = (not runtimeOnly and argument) or "testing/legacy-compatibility"
if branch ~= "testing/public-alpha" and branch ~= "testing/legacy-compatibility" then
    error("Unsupported HELIOS installation branch", 0)
end
local BRANCH_API = "https://api.github.com/repos/" .. REPOSITORY .. "/commits/" .. branch:gsub("/", "%%2F")
local BASE_URL
local INSTALL_DIR, LOCAL_STAGE = "/helios", "/.helios-install"
local DOWNLOAD_NONCE

-- The installer must carry its own small catalogue because the selected
-- language package is not available until after installation completes.
local installerLanguage = "en_us"
local installerStrings = {
    es_es = {
        installer="Instalador", suite="Suite de gestion de energia industrial",
        accessibility="Accesibilidad", select_accessibility="Selecciona el perfil de color de accesibilidad:",
        high_contrast="Alto contraste (predeterminado de HELIOS)", classic="Clasico",
        category="Instalador modular", select_category="Selecciona una categoria de instalacion:",
        mainframe="Instalar mainframe", terminal="Instalar terminal remoto", modules="Modulos",
        select_module="Selecciona un modulo:", probe="Sonda de hardware (una ejecucion, solo lectura)",
        guardian="Guardian del reactor draconico", optional="Funciones opcionales",
        event_viewer="Instalar visor de eventos?", terminal_config="Configuracion del terminal remoto",
        select_view="Selecciona la vista del terminal:", all_systems="Todos los sistemas",
        reactors="Reactores", turbines="Turbinas", power_storage="Almacenamiento de energia",
        network="Proteccion de red", enable_network="Activar la proteccion de red HELIOS en este ordenador?",
        reading="Leyendo el manifiesto de paquetes", role="Funcion", packages="Paquetes", files="Archivos",
        download="Descarga", install_prompt="Instalar estos paquetes de HELIOS?",
        downloading="Descargando paquetes seleccionados", complete="Instalacion completa",
        installed="instalado correctamente.", installed_only="Instalado solamente",
        reboot="HELIOS se iniciara despues de reiniciar.", run_now="Ejecutar ahora con: helios",
        cancelled="Instalacion cancelada.", failed="La instalacion de HELIOS ha fallado:",
        invalid_choice="Introduce un numero de la lista.", existing_startup="Se encontro un programa de inicio existente.",
        preserve_startup="Conservarlo y crear un directorio de inicio?"
    },
    fr_ca = {
        installer="Programme d'installation", suite="Suite de gestion energetique industrielle",
        accessibility="Accessibilite", select_accessibility="Selectionnez le profil de couleurs d'accessibilite :",
        high_contrast="Contraste eleve (valeur HELIOS)", classic="Classique",
        category="Installation modulaire", select_category="Selectionnez une categorie d'installation :",
        mainframe="Installer l'ordinateur central", terminal="Installer un terminal distant", modules="Modules",
        select_module="Selectionnez un module :", probe="Sonde materielle (une execution, lecture seule)",
        guardian="Gardien du reacteur draconique", optional="Fonctions facultatives",
        event_viewer="Installer le journal des evenements?", terminal_config="Configuration du terminal distant",
        select_view="Selectionnez l'affichage du terminal :", all_systems="Tous les systemes",
        reactors="Reacteurs", turbines="Turbines", power_storage="Stockage d'energie",
        network="Protection du reseau", enable_network="Activer la protection reseau HELIOS sur cet ordinateur?",
        reading="Lecture du manifeste des paquets", role="Role", packages="Paquets", files="Fichiers",
        download="Telechargement", install_prompt="Installer ces paquets HELIOS?",
        downloading="Telechargement des paquets selectionnes", complete="Installation terminee",
        installed="installe avec succes.", installed_only="Installe seulement",
        reboot="HELIOS demarrera apres le redemarrage.", run_now="Executer maintenant avec : helios",
        cancelled="Installation annulee.", failed="Echec de l'installation de HELIOS :",
        invalid_choice="Entrez un numero de la liste.", existing_startup="Un programme de demarrage existe deja.",
        preserve_startup="Le conserver et creer un repertoire de demarrage?"
    },
    de_de = {
        installer="Installationsprogramm", suite="Industrielle Energieverwaltung",
        accessibility="Barrierefreiheit", select_accessibility="Barrierefreies Farbprofil waehlen:",
        high_contrast="Hoher Kontrast (HELIOS-Standard)", classic="Klassisch",
        category="Modulare Installation", select_category="Installationskategorie waehlen:",
        mainframe="Mainframe installieren", terminal="Remote-Terminal installieren", modules="Module",
        select_module="Modul waehlen:", probe="Hardware-Sonde (einmalig, nur lesend)",
        guardian="Draconic-Reaktorwaechter", optional="Optionale Funktionen",
        event_viewer="Ereignisanzeige installieren?", terminal_config="Remote-Terminal-Konfiguration",
        select_view="Terminalansicht waehlen:", all_systems="Alle Systeme", reactors="Reaktoren",
        turbines="Turbinen", power_storage="Energiespeicher", network="Netzwerkschutz",
        enable_network="HELIOS-Netzwerkschutz auf diesem Computer aktivieren?",
        reading="Paketmanifest wird gelesen", role="Rolle", packages="Pakete", files="Dateien",
        download="Download", install_prompt="Diese HELIOS-Pakete installieren?",
        downloading="Ausgewaehlte Pakete werden geladen", complete="Installation abgeschlossen",
        installed="erfolgreich installiert.", installed_only="Nur installiert",
        reboot="HELIOS startet nach dem Neustart.", run_now="Jetzt ausfuehren mit: helios",
        cancelled="Installation abgebrochen.", failed="HELIOS-Installation fehlgeschlagen:",
        invalid_choice="Bitte eine Nummer aus der Liste eingeben.", existing_startup="Ein vorhandenes Startprogramm wurde gefunden.",
        preserve_startup="Beibehalten und ein Startverzeichnis erstellen?"
    }
}
local englishStrings = {
    installer="Installer", suite="Industrial Power Management Suite", accessibility="Accessibility",
    select_accessibility="Select accessibility colour profile:", high_contrast="High contrast (HELIOS default)",
    classic="Classic", category="Modular Installer", select_category="Select an installation category:",
    mainframe="Install Mainframe", terminal="Install Remote Terminal", modules="Modules",
    select_module="Select a module:", probe="Hardware Probe (run once, read-only)",
    guardian="Draconic Reactor Guardian", optional="Optional Features", event_viewer="Install Event Viewer?",
    terminal_config="Remote Terminal Configuration", select_view="Select the terminal view:",
    all_systems="All systems", reactors="Reactors", turbines="Turbines", power_storage="Power storage",
    network="Network Protection", enable_network="Enable HELIOS network protection on this computer?",
    reading="Reading Package Manifest", role="Role", packages="Packages", files="Files", download="Download",
    install_prompt="Install these HELIOS packages?", downloading="Downloading Selected Packages",
    complete="Installation Complete", installed="installed successfully.", installed_only="Installed only",
    reboot="HELIOS will start after reboot.", run_now="Run now with: helios", cancelled="Installation cancelled.",
    failed="HELIOS installation failed:", invalid_choice="Please enter a number from the list.",
    existing_startup="An existing startup program was found.", preserve_startup="Preserve it and create a startup directory?"
}
local function it(key)
    local selected = installerStrings[installerLanguage]
    return selected and selected[key] or englishStrings[key] or key
end

local function colour(value) if term.isColor() then term.setTextColor(value) end end
local function title(value)
    term.setBackgroundColor(colors.black);term.clear();term.setCursorPos(1, 1)
    colour(colors.yellow);print("HELIOS");colour(colors.white)
    print(it("suite"))
    colour(colors.lightGray);print(tostring(value or it("installer")) .. "  " .. VERSION);print("")
    colour(colors.white)
end
local function confirm(prompt, defaultYes)
    write(prompt .. (defaultYes and " [Y/n] " or " [y/N] "))
    local answer = read():lower()
    if answer == "" then return defaultYes == true end
    return answer == "y" or answer == "yes"
end
local function choose(prompt, options, defaultIndex, hiddenOptions)
    while true do
        print(prompt)
        for index, option in ipairs(options) do
            print((index == defaultIndex and "* " or "  ") .. index .. ") " .. option.label)
        end
        write("> ");local answer = read()
        if answer == "" and defaultIndex then return options[defaultIndex].value end
        local hidden = hiddenOptions and hiddenOptions[answer:lower()]
        if hidden then return hidden end
        local index = tonumber(answer)
        if index and options[index] then return options[index].value end
        colour(colors.red);print(it("invalid_choice"));colour(colors.white)
    end
end
local function selectLanguage(existing)
    title("Language / Idioma / Langue / Sprache")
    local options = {
        {label="English (US)",value="en_us"},{label="Francais (Canada)",value="fr_ca"},
        {label="Deutsch",value="de_de"},{label="Espanol",value="es_es"},
    }
    local selected = 1
    for index, option in ipairs(options) do if option.value == existing then selected = index end end
    return choose("Select installer language:", options, selected, { p = "en_pi" })
end
local function selectAccessibility(existing)
    title(it("accessibility"))
    local options = {
        {label=it("high_contrast"),value="high_contrast"},
        {label=it("classic"),value="standard"},{label="Deuteranopia",value="deuteranopia"},
        {label="Protanopia",value="protanopia"},{label="Tritanopia",value="tritanopia"},
    }
    local selected = 1
    for index, option in ipairs(options) do if option.value == existing then selected = index end end
    return choose(it("select_accessibility"), options, selected)
end
-- BEGIN GENERATED COMPAT
local compat = (function()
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
-- END GENERATED COMPAT

if runtimeOnly then compat.showReport(compat.inspect(nil, "runtime")); return end

local function fetch(url)
    if not http or type(http.get) ~= "function" then
        error("CC:Tweaked HTTP is disabled. Enable HTTP and run the HELIOS installer again.", 0)
    end
    local separator = url:find("?", 1, true) and "&" or "?"
    local response, reason = http.get(url .. separator .. "helios_install=" .. DOWNLOAD_NONCE, nil, true)
    if not response then error("Could not download " .. url .. ": " .. tostring(reason), 0) end
    local contents = response.readAll();response.close();return contents
end
local function pinRevision()
    if BASE_URL then return end
    local encoded = fetch(BRANCH_API)
    local ok, revision = pcall(compat.decodeJSON, encoded)
    local sha = ok and type(revision) == "table" and revision.sha or nil
    if type(sha) ~= "string" or not sha:match("^[0-9a-f]+$") or #sha ~= 40 then
        error("Could not resolve the HELIOS testing branch to a Git revision.", 0)
    end
    BASE_URL = "https://raw.githubusercontent.com/" .. REPOSITORY .. "/" .. sha
end
local function writeFile(path, contents)
    local parent = fs.getDir(path)
    if parent ~= "" and not fs.exists(parent) then fs.makeDir(parent) end
    local handle, reason = fs.open(path, "wb")
    if not handle then error("Could not write " .. path .. ": " .. tostring(reason), 0) end
    handle.write(contents);handle.close()
end
local function safePath(path)
    return type(path) == "string" and path ~= "" and path:sub(1, 1) ~= "/" and
        not path:find("..", 1, true) and not path:find("\\", 1, true)
end
local function loadManifest()
    pinRevision()
    local encoded = fetch(BASE_URL .. "/packages/manifest.json")
    local ok, manifest = pcall(compat.decodeJSON, encoded)
    if not ok or type(manifest) ~= "table" or manifest.schema_version ~= 1 or
       manifest.core_version ~= VERSION or type(manifest.packages) ~= "table" then
        error("The HELIOS package manifest is invalid or belongs to another Core version.", 0)
    end
    return manifest
end
local function resolvePackages(manifest, requested)
    local ordered, included, visiting = {}, {}, {}
    local function include(id)
        if included[id] then return end
        if visiting[id] then error("Package dependency cycle involving " .. tostring(id), 0) end
        local package = manifest.packages[id]
        if type(package) ~= "table" or type(package.files) ~= "table" or type(package.required) ~= "table" then
            error("Package is missing or invalid: " .. tostring(id), 0)
        end
        visiting[id] = true
        for _, dependency in ipairs(package.required) do include(dependency) end
        visiting[id] = nil;included[id] = true;ordered[#ordered + 1] = id
    end
    for _, id in ipairs(requested) do include(id) end
    return ordered
end
local function packageFiles(manifest, packageIds)
    local files, destinations, total = {}, {}, 0
    for _, id in ipairs(packageIds) do
        for _, file in ipairs(manifest.packages[id].files) do
            if not safePath(file.source) or not safePath(file.path) or type(file.bytes) ~= "number" then
                error("Package " .. id .. " contains an unsafe file entry.", 0)
            end
            if destinations[file.path] and destinations[file.path] ~= file.source then
                error("Packages disagree about destination " .. file.path, 0)
            end
            if not destinations[file.path] then
                destinations[file.path] = file.source;files[#files + 1] = file;total = total + file.bytes
            end
        end
    end
    table.sort(files, function(a, b) return a.path < b.path end)
    return files, total
end
local function existingConfig()
    local path = fs.combine(INSTALL_DIR, "config.lua")
    if not fs.exists(path) then return nil end
    local ok, value = pcall(dofile, path)
    return ok and type(value) == "table" and value or nil
end
local function removePrograms()
    if not fs.exists(INSTALL_DIR) then return end
    for _, name in ipairs({ "core", "draconic", "gui", "mainframe", "modules", "runtime", "terminal", "tools", "helios.lua" }) do
        local path = fs.combine(INSTALL_DIR, name)
        if fs.exists(path) then fs.delete(path) end
    end
end
local function externalStage(requiredBytes)
    if not fs.getDrive then return nil end
    local localDrive = fs.getDrive("/")
    for _, name in ipairs(fs.list("/")) do
        local mount = "/" .. name
        if fs.isDir(mount) and fs.getDrive(mount) ~= localDrive and
           (not fs.isReadOnly or not fs.isReadOnly(mount)) then
            local free = fs.getFreeSpace(mount)
            if type(free) == "number" and free >= requiredBytes then
                return fs.combine(mount, ".helios-install"), mount
            end
        end
    end
end
local function installStage(stage)
    if not fs.exists(INSTALL_DIR) then fs.makeDir(INSTALL_DIR) end
    local sameDrive = not fs.getDrive or fs.getDrive(stage) == fs.getDrive(INSTALL_DIR)
    for _, name in ipairs(fs.list(stage)) do
        local source, destination = fs.combine(stage, name), fs.combine(INSTALL_DIR, name)
        if name == "lang" and fs.isDir(source) then
            if not fs.exists(destination) then fs.makeDir(destination) end
            for _, child in ipairs(fs.list(source)) do
                local target = fs.combine(destination, child)
                if fs.exists(target) then fs.delete(target) end
                if sameDrive then fs.move(fs.combine(source, child), target)
                else fs.copy(fs.combine(source, child), target) end
            end
        else
            if fs.exists(destination) then fs.delete(destination) end
            if sameDrive then fs.move(source, destination) else fs.copy(source, destination) end
        end
    end
    fs.delete(stage)
end
local function installStartup()
    if fs.exists("/startup") and not fs.isDir("/startup") then
        print(it("existing_startup"))
        if not confirm(it("preserve_startup"), true) then return false end
        local temporary = "/.helios-existing-startup.lua"
        if fs.exists(temporary) then fs.delete(temporary) end
        fs.move("/startup", temporary);fs.makeDir("/startup");fs.move(temporary, "/startup/00-user.lua")
    elseif not fs.exists("/startup") then fs.makeDir("/startup") end
    if fs.exists("/startup/99-helios.lua") then fs.delete("/startup/99-helios.lua") end
    writeFile("/startup/50-helios.lua", 'shell.run("/helios/helios.lua")\n');return true
end
local function configure(previous, role, language, accessibility, logging, renderer, display, guardianId, networkEnabled, networkKey)
    local config = previous or {}
    config.version = VERSION;config.releaseBranch = branch;config.role = role;config.computerId = os.getComputerID();config.display = display
    config.ui = config.ui or {};config.ui.language = language
    config.ui.accessibilityProfile = accessibility or "high_contrast"
    config.ui.statusSymbols = config.ui.statusSymbols ~= false;config.ui.renderer = renderer or "default"
    config.network = config.network or {};if role == "profiler" then config.network.guardianId = guardianId end
    config.network.securityEnabled = networkEnabled == true
    config.network.securityKey = networkEnabled and networkKey or ""
    config.logging = config.logging or {};config.logging.enabled = logging == true
    config.logging.retentionDays = tonumber(config.logging.retentionDays) or 7
    config.control = config.control or {};config.control.mode = "automatic"
    config.control.actuatorsEnabled = role == "mainframe";return config
end

local function run()
    compat.requireReady(compat.inspect(nil, "bootstrap"))
    DOWNLOAD_NONCE = tostring(os.epoch and os.epoch("utc") or os.getComputerID())
    local previous = existingConfig()
    local previousUi = previous and previous.ui or {}
    local language = selectLanguage(previousUi.language)
    installerLanguage = language
    local accessibility = selectAccessibility(previousUi.accessibilityProfile)
    title(it("category"))
    local defaultCategory = previous and previous.role == "terminal" and 2 or
        (previous and (previous.role == "guardian" or previous.role == "profiler") and 3 or 1)
    local category = choose(it("select_category"), {
        {label=it("mainframe"),value="mainframe"},
        {label=it("terminal"),value="terminal"},
        {label=it("modules"),value="modules"},
    }, defaultCategory)
    local role = category
    if category == "modules" then
        title(it("modules"))
        local module = choose(it("select_module"), {
            {label=it("probe"),value="probe"},
            {label=it("guardian"),value="guardian"},
        }, previous and previous.role == "guardian" and 2 or 1, { d = "profiler" })
        if module == "probe" then
            title("Hardware Probe")
            local temporary = "/.helios-probe-run.lua"
            if fs.exists(temporary) then fs.delete(temporary) end
            writeFile(temporary, fetch(BASE_URL .. "/discovery_probe.lua"))
            local ran, probeReason = shell.run(temporary)
            if fs.exists(temporary) then fs.delete(temporary) end
            if not ran then error("Hardware Probe failed: " .. tostring(probeReason), 0) end
            return
        end
        role = module
    end
    compat.requireReady(compat.inspect(nil, "runtime"))
    local requested, logging = { role }, false
    if language ~= "en_us" then requested[#requested + 1] = "language_" .. language end
    if role == "mainframe" then
        title(it("optional"))
        logging = confirm(it("event_viewer"), previous == nil or not previous.logging or previous.logging.enabled ~= false)
        if logging then requested[#requested + 1] = "captains_log" end
    end
    local renderer = previousUi.renderer or "default"
    if role == "mainframe" or role == "terminal" then
        -- The official GUI is available in HELIOS's GUI selector. Installation
        -- does not choose or activate a GUI on the operator's behalf.
        requested[#requested + 1] = "control_room"
    end
    local display, guardianId
    if role == "terminal" then
        title(it("terminal_config"))
        display = choose(it("select_view"), {
            {label=it("all_systems"),value="all"},{label=it("reactors"),value="reactor"},
            {label=it("turbines"),value="turbine"},{label=it("power_storage"),value="battery"},
        }, 1)
    elseif role == "profiler" then
        title("Profiler Pairing")
        print("Enter the Draconic Guardian computer ID:");write("> ");guardianId = tonumber(read())
        if not guardianId or guardianId < 0 or guardianId ~= math.floor(guardianId) then
            error("Guardian computer ID must be a whole number.", 0)
        end
    end

    local networkEnabled = previous and type(previous.network) == "table" and
        previous.network.securityEnabled == true or false
    local networkKey = ""
    if networkEnabled and type(previous.network.securityKey) == "string" then
        networkKey = previous.network.securityKey
    end
    local modemDetected = false
    for _, name in ipairs(peripheral.getNames()) do
        for _, kind in ipairs({ peripheral.getType(name) }) do
            if kind == "modem" then modemDetected = true break end
        end
        if modemDetected then break end
    end
    if modemDetected then title(it("network")) end
    if modemDetected and confirm(it("enable_network"), networkEnabled) then
        print(networkEnabled and "Enter a new HELIOS network key, or leave blank to keep the current network key:" or
            "Enter the shared HELIOS network key (8-128 characters):")
        write("> ");local entered = read("*")
        if entered ~= "" then
            print("Re-enter the HELIOS network key to verify it:")
            write("> ");local verified = read("*")
            if entered ~= verified then error("The HELIOS network keys do not match. No changes were made.", 0) end
            networkKey = entered
        end
        if #networkKey < 8 or #networkKey > 128 then error("Network keys must contain 8-128 characters.", 0) end
        networkEnabled = true
    elseif modemDetected then networkEnabled = false;networkKey = "" end

    title(it("reading"))
    local manifest = loadManifest();local packageIds = resolvePackages(manifest, requested)
    local files, payloadBytes = packageFiles(manifest, packageIds)
    print(it("role") .. ": " .. role);print(it("packages") .. ": " .. #packageIds);print(it("files") .. ": " .. #files)
    print(it("download") .. ": approximately " .. math.ceil(payloadBytes / 1024) .. " KiB")
    if not confirm(it("install_prompt"), true) then print(it("cancelled"));return end

    local config = configure(previous, role, language, accessibility, logging, renderer, display, guardianId, networkEnabled, networkKey)
    local required, localFree = payloadBytes + (32 * 1024), fs.getFreeSpace("/")
    local stage, mount = LOCAL_STAGE
    if type(localFree) == "number" and localFree < required then
        local external, externalMount = externalStage(required)
        if external then stage, mount = external, externalMount end
    end
    local lowSpace = not mount and type(localFree) == "number" and localFree < required
    if lowSpace then
        title("Low-Space Upgrade")
        print("Preserving configuration, calibration, data, and installed languages.")
        print("Removing the old program payload before downloading this role...")
        removePrograms();localFree = fs.getFreeSpace("/")
        if type(localFree) == "number" and localFree < required then
            error("This role needs approximately " .. required .. " free bytes; only " .. localFree .. " are available.", 0)
        end
    elseif mount then print("Using " .. mount .. " as the temporary installation workspace.") end

    if fs.exists(stage) then fs.delete(stage) end;fs.makeDir(stage);title(it("downloading"))
    for index, file in ipairs(files) do
        term.setCursorPos(1, 6);term.clearLine();write(index .. "/" .. #files .. "  " .. file.path)
        local contents = fetch(BASE_URL .. "/" .. file.source)
        if #contents ~= file.bytes then fs.delete(stage);error("Size verification failed for " .. file.source .. " (expected " .. file.bytes .. ", received " .. #contents .. " bytes)", 0) end
        writeFile(fs.combine(stage, file.path), contents)
    end
    writeFile(fs.combine(stage, "config.lua"), "return " .. textutils.serialize(config))
    if not lowSpace then removePrograms() end
    if mount then
        local finalFree = fs.getFreeSpace("/")
        if type(finalFree) == "number" and finalFree < payloadBytes + 4096 then
            error("The selected packages do not fit on this computer after preserving its data.", 0)
        end
    end
    installStage(stage);writeFile("/helios.lua", 'shell.run("/helios/helios.lua", ...)\n')
    local startup = installStartup();title(it("complete"))
    colour(colors.lime);print("HELIOS " .. VERSION .. " " .. it("installed"));colour(colors.white)
    print(it("installed_only") .. ": " .. table.concat(packageIds, ", "))
    print(startup and it("reboot") or it("run_now"))
end

local ok, reason = pcall(run)
if not ok then colour(colors.red);print("");print(it("failed"));print(tostring(reason));colour(colors.white) end
