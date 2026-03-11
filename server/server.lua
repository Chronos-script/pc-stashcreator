local QBCore = exports['qb-core']:GetCoreObject()

-- JSON file used to persist stash configurations across server restarts
local STASH_FILE = 'stashes.json'

-- In-memory table holding all created stashes indexed by their unique ID
local StashRegistry = {}

-- =====================================================================
-- DATA PERSISTENCE
-- =====================================================================

--- Loads stash configurations from the local JSON file into StashRegistry.
--- Called once on resource start so all stashes survive reboots.
local function LoadStashes()
    local rawData = LoadResourceFile(GetCurrentResourceName(), STASH_FILE)
    if rawData and rawData ~= '' then
        local decoded = json.decode(rawData)
        if type(decoded) == 'table' then
            StashRegistry = decoded
            print(('[pc-stashcreator] Loaded %d stash(es) from file.'):format(#StashRegistry))
        end
    else
        print('[pc-stashcreator] No stash file found, starting fresh.')
    end
end

--- Serialises StashRegistry to disk. Called every time a new stash is created.
local function SaveStashes()
    SaveResourceFile(GetCurrentResourceName(), STASH_FILE, json.encode(StashRegistry, { indent = true }), -1)
end

AddEventHandler('onResourceStart', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    LoadStashes()
end)

-- =====================================================================
-- HELPERS
-- =====================================================================

--- Returns true if the given player source has an admin group defined in Config.
---@param src number  Player server source
local function IsAdmin(src)
    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return false end
    local group = Player.PlayerData.group
    for _, adminGroup in ipairs(Config.AdminGroups) do
        if group == adminGroup then return true end
    end
    return false
end

--- Finds and returns a stash entry by its unique ID, or nil if not found.
---@param stashId string
local function FindStash(stashId)
    for _, stash in ipairs(StashRegistry) do
        if stash.id == stashId then
            return stash
        end
    end
    return nil
end

-- =====================================================================
-- NETWORK EVENTS
-- =====================================================================

--- Sends the full stash list to the requesting client so it can build
--- qb-target interaction zones at the correct world positions.
RegisterNetEvent('pc-stashcreator:server:GetStashes', function()
    local src = source
    TriggerClientEvent('pc-stashcreator:client:LoadStashes', src, StashRegistry)
end)

--- Receives a new stash definition from an admin client, validates it,
--- persists it, registers it with qs-inventory (standard type only),
--- then broadcasts the new entry to all connected clients.
RegisterNetEvent('pc-stashcreator:server:CreateStash', function(stashData)
    local src = source

    -- Server-side admin verification (never trust the client alone)
    if not IsAdmin(src) then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'You do not have permission to create stashes.' })
        return
    end

    -- Basic payload validation
    if type(stashData) ~= 'table'
        or type(stashData.name) ~= 'string'
        or stashData.name == ''
        or not stashData.type
        or not stashData.coords
    then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'Invalid stash data received.' })
        return
    end

    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return end

    -- Build a URL-safe unique ID: stash_<sanitised_name>_<timestamp>
    local sanitised = stashData.name:lower():gsub('[^%w]+', '_'):gsub('^_+', ''):gsub('_+$', '')
    local stashId    = 'stash_' .. sanitised .. '_' .. tostring(os.time())

    stashData.id        = stashId
    stashData.createdBy = Player.PlayerData.citizenid
    stashData.createdAt = os.time()

    -- Standard stashes are pre-registered so they are immediately accessible.
    -- Personal and Locker stashes are registered on-demand when first opened.
    if stashData.type == 'standard' then
        exports['qs-inventory']:RegisterStash(src, stashId, stashData.slots, stashData.weight)
    end

    table.insert(StashRegistry, stashData)
    SaveStashes()

    -- Push the new zone to every connected client
    TriggerClientEvent('pc-stashcreator:client:AddStash', -1, stashData)

    TriggerClientEvent('ox_lib:notify', src, {
        type        = 'success',
        description = ('Stash "%s" created successfully!'):format(stashData.name),
    })

    print(('[pc-stashcreator] %s created stash: %s (type: %s)'):format(
        Player.PlayerData.citizenid, stashId, stashData.type
    ))
end)

--- Handles a player's request to open a stash.
--- Enforces job restrictions, builds the final stash ID depending on type,
--- registers it with qs-inventory for the requesting player, then signals
--- the client to open the inventory UI.
RegisterNetEvent('pc-stashcreator:server:OpenStash', function(baseStashId, stashType, lockerNum)
    local src    = source
    local Player = QBCore.Functions.GetPlayer(src)
    if not Player then return end

    -- Retrieve the base stash configuration saved on disk
    local baseStash = FindStash(baseStashId)
    if not baseStash then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'This stash no longer exists.' })
        return
    end

    -- Job restriction check (server-side — cannot be bypassed by the client)
    if baseStash.jobRestriction and baseStash.jobRestriction ~= '' then
        if Player.PlayerData.job.name ~= baseStash.jobRestriction then
            TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'You are not authorised to access this stash.' })
            return
        end
    end

    -- Personal: each player gets their own instance identified by citizenid
    -- Locker:   each numbered locker is a distinct inventory (1-100)
    -- Standard: single shared inventory
    local finalStashId

    if stashType == 'personal' then
        finalStashId = baseStashId .. '_' .. Player.PlayerData.citizenid

    elseif stashType == 'locker' then
        local num = tonumber(lockerNum)
        if not num or num < 1 or num > 100 then
            TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'Invalid locker number.' })
            return
        end
        finalStashId = baseStashId .. '_' .. tostring(num)

    else
        finalStashId = baseStashId
    end

    -- Register (or re-register) the stash for this player before opening
    exports['qs-inventory']:RegisterStash(src, finalStashId, baseStash.slots, baseStash.weight)

    -- Tell the client to trigger the qs-inventory open events
    TriggerClientEvent('pc-stashcreator:client:OpenStashInventory', src, finalStashId)
end)
