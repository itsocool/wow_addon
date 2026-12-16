local _, addon = ...
local LIMIT = 10000
local db, version, started

local function field(value)
    if issecretvalue and issecretvalue(value) then return "<hidden>" end
    if type(value) == "table" then return tostring(value.itemID or "<table>") end
    if value == nil then return "-" end
    return tostring(value):gsub("[\r\n]", " ")
end

-- Store only final strings, never references to listings, orders or event tables.
function addon.DebugEnabled()
    return db and db.debugEnabled
end

function addon.Log(tag, ...)
    if not addon.DebugEnabled() then return end
    local log = db.debugLog
    local parts = { string.format("#%d [%s +%.0fms] [%s]", log.sequence + 1,
        date("%Y-%m-%d %H:%M:%S"), (GetTime() - started) * 1000, tag) }
    for i = 1, select("#", ...), 2 do
        local key, value = select(i, ...)
        parts[#parts + 1] = key .. "=" .. field(value)
    end
    log.entries[log.sequence % LIMIT + 1] = table.concat(parts, " ")
    log.sequence = log.sequence + 1
end

function addon.InitDebug(saved, build)
    db, version, started = saved, build, GetTime()
    db.debugLog = db.debugLog or { sequence = 0, entries = {} }
    addon.Log("SESSION", "version", version)
end

function addon.DebugCommand(message)
    local command = (message or ""):lower():match("^%s*(.-)%s*$")
    if command ~= "debug" and not command:match("^debug%s") then return false end
    local action = command:match("^debug%s+(.+)$")
    if action == "on" then
        db.debugEnabled = true
        addon.Log("DEBUG", "enabled", true, "version", version)
    elseif action == "off" then
        addon.Log("DEBUG", "enabled", false)
        db.debugEnabled = false
    elseif action == "clear" then
        db.debugLog = { sequence = 0, entries = {} }
    elseif action == "show" then
        local log = db.debugLog
        for i = math.max(0, log.sequence - 20), log.sequence - 1 do
            print((log.entries[i % LIMIT + 1]:gsub("|", "||")))
        end
    else
        print("/fbw debug on | off | show | clear")
    end
    print(string.format("[FBW] 디버그 %s · 기록 %d건", db.debugEnabled and "켜짐" or "꺼짐", #db.debugLog.entries))
    return true
end
