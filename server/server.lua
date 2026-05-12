local QBCore = exports['qb-core']:GetCoreObject()

-- Existing DB table used only for read/write sync (table is NOT created here)
local STASH_DB_TABLE = (Config.StashDbTable and Config.StashDbTable ~= '') and Config.StashDbTable or 'pc_stashcreator_stashes'
local INVENTORY_STASH_TABLE = (Config.InventoryStashTable and Config.InventoryStashTable ~= '') and Config.InventoryStashTable or 'inventory_stash'
local INVENTORY_STASH_COLUMN = (Config.InventoryStashColumn and Config.InventoryStashColumn ~= '') and Config.InventoryStashColumn or 'stash'

-- In-memory table holding all created stashes indexed by their unique ID
local StashRegistry = {}

--- Normalizes a stash row to the format expected by the client/JSON file.
---@param stash table
---@return table
local function NormalizeStash(stash)
    local coords = stash.coords
    if type(coords) == 'string' then
        coords = json.decode(coords) or {}
    end

    return {
        id = stash.id,
        name = stash.name,
        type = stash.type,
        slots = tonumber(stash.slots) or Config.DefaultSlots,
        weight = tonumber(stash.weight) or Config.DefaultWeight,
        jobRestriction = stash.jobRestriction,
        coords = {
            x = tonumber(coords and coords.x) or 0.0,
            y = tonumber(coords and coords.y) or 0.0,
            z = tonumber(coords and coords.z) or 0.0,
        },
        createdBy = stash.createdBy,
        createdAt = tonumber(stash.createdAt) or os.time(),
    }
end

-- =====================================================================
-- DATA PERSISTENCE
-- =====================================================================

--- Loads stash configurations from existing DB metadata table.
local function LoadStashes()
    StashRegistry = {}

    if GetResourceState('oxmysql') ~= 'started' or not MySQL then
        print('[pulsar-stashcreator] oxmysql not started, stash metadata cannot be loaded.')
        return
    end

    local ok, rows = pcall(function()
        return MySQL.query.await(('SELECT * FROM `%s`'):format(STASH_DB_TABLE))
    end)

    if not ok or type(rows) ~= 'table' then
        print(('[pulsar-stashcreator] Failed to load stash metadata from table "%s".'):format(STASH_DB_TABLE))
        return
    end

    for i = 1, #rows do
        StashRegistry[#StashRegistry + 1] = NormalizeStash(rows[i])
    end

    print(('[pulsar-stashcreator] Loaded %d stash(es) from DB table "%s".'):format(#StashRegistry, STASH_DB_TABLE))
end

--- Writes/updates one stash metadata row to the existing DB table.
---@param stash table
local function SaveStashMeta(stash)
    if GetResourceState('oxmysql') ~= 'started' or not MySQL then return end
    if not stash or not stash.id then return end

    pcall(function()
        MySQL.insert.await(([[
            INSERT INTO `%s` (`id`, `name`, `type`, `slots`, `weight`, `jobRestriction`, `coords`, `createdBy`, `createdAt`)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                `name` = VALUES(`name`),
                `type` = VALUES(`type`),
                `slots` = VALUES(`slots`),
                `weight` = VALUES(`weight`),
                `jobRestriction` = VALUES(`jobRestriction`),
                `coords` = VALUES(`coords`),
                `createdBy` = VALUES(`createdBy`),
                `createdAt` = VALUES(`createdAt`)
        ]]):format(STASH_DB_TABLE), {
            stash.id,
            stash.name,
            stash.type,
            tonumber(stash.slots) or Config.DefaultSlots,
            tonumber(stash.weight) or Config.DefaultWeight,
            stash.jobRestriction,
            json.encode(stash.coords or { x = 0.0, y = 0.0, z = 0.0 }),
            stash.createdBy,
            tonumber(stash.createdAt) or os.time(),
        })
    end)
end

--- Fetches all unique stash identifiers from inventory table/column.
---@return table
local function GetInventoryStashList()
    if GetResourceState('oxmysql') ~= 'started' or not MySQL then
        return {}
    end

    local ok, rows = pcall(function()
        return MySQL.query.await((
            'SELECT DISTINCT `%s` AS stashName FROM `%s` WHERE `%s` IS NOT NULL AND `%s` <> "" ORDER BY `%s` ASC'
        ):format(INVENTORY_STASH_COLUMN, INVENTORY_STASH_TABLE, INVENTORY_STASH_COLUMN, INVENTORY_STASH_COLUMN, INVENTORY_STASH_COLUMN))
    end)

    if not ok or type(rows) ~= 'table' then
        return {}
    end

    local list = {}
    for i = 1, #rows do
        local dbName = tostring(rows[i].stashName or '')
        if dbName ~= '' then
            local cleanId = dbName:gsub('^Stash_', '')
            list[#list + 1] = {
                id = cleanId,
                dbStashName = dbName,
                name = cleanId,
                type = 'database',
                slots = 'n/a',
                weight = 'n/a',
                jobRestriction = nil,
                coords = { x = 0.0, y = 0.0, z = 0.0 },
                createdBy = nil,
                createdAt = nil,
            }
        end
    end

    return list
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
    local group = Player.PlayerData and Player.PlayerData.group

    for _, adminGroup in ipairs(Config.AdminGroups) do
        -- Legacy/group-based check
        if group == adminGroup then
            return true
        end

        -- QBCore permission check (recommended on newer setups)
        if QBCore.Functions.HasPermission and QBCore.Functions.HasPermission(src, adminGroup) then
            return true
        end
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

--- Finds and returns stash index + stash data for a given ID.
---@param stashId string
---@return number|nil, table|nil
local function FindStashIndex(stashId)
    for i = 1, #StashRegistry do
        if StashRegistry[i].id == stashId then
            return i, StashRegistry[i]
        end
    end
    return nil, nil
end

-- =====================================================================
-- NETWORK EVENTS
-- =====================================================================

--- Sends the full stash list to the requesting client so it can build
--- qb-target interaction zones at the correct world positions.
RegisterNetEvent('pulsar-stashcreator:server:GetStashes', function()
    local src = source
    TriggerClientEvent('pulsar-stashcreator:client:LoadStashes', src, StashRegistry)
end)

--- Sends a formatted list of all created stashes to an admin client.
--- This is used by /stashlist to inspect existing stash definitions.
RegisterNetEvent('pulsar-stashcreator:server:GetStashList', function()
    local src = source

    if not IsAdmin(src) then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'You do not have permission to view stash list.' })
        return
    end

    TriggerClientEvent('pulsar-stashcreator:client:ShowStashList', src, GetInventoryStashList())
end)

--- Deletes one stash from DB + memory and removes its zone client-side.
RegisterNetEvent('pulsar-stashcreator:server:DeleteStash', function(stashId)
    local src = source

    if not IsAdmin(src) then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'You do not have permission to delete stashes.' })
        return
    end

    if type(stashId) ~= 'string' or stashId == '' then
        TriggerClientEvent('ox_lib:notify', src, { type = 'error', description = 'Invalid stash ID.' })
        return
    end

    local index, stash = FindStashIndex(stashId)
    if index then
        table.remove(StashRegistry, index)
    end

    -- Remove stash rows from qs-inventory DB table.
    -- We try both raw ID and Stash_ prefixed ID for maximum compatibility.
    if GetResourceState('oxmysql') == 'started' and MySQL then
        pcall(function()
            MySQL.update.await((
                'DELETE FROM `%s` WHERE `%s` = ? OR `%s` = ?'
            ):format(INVENTORY_STASH_TABLE, INVENTORY_STASH_COLUMN, INVENTORY_STASH_COLUMN), {
                stashId,
                'Stash_' .. stashId,
            })
        end)

        -- Optional cleanup in metadata table (if the row exists).
        pcall(function()
            MySQL.update.await(('DELETE FROM `%s` WHERE `id` = ?'):format(STASH_DB_TABLE), { stashId })
        end)
    end

    TriggerClientEvent('pulsar-stashcreator:client:RemoveStash', -1, stashId)
    TriggerClientEvent('pulsar-stashcreator:client:ShowStashList', src, GetInventoryStashList())
    TriggerClientEvent('ox_lib:notify', src, {
        type = 'success',
        description = ('Stash "%s" deleted from DB.'):format((stash and stash.name) or stashId),
    })
end)

--- Receives a new stash definition from an admin client, validates it,
--- persists it, registers it with qs-inventory (standard type only),
--- then broadcasts the new entry to all connected clients.
RegisterNetEvent('pulsar-stashcreator:server:CreateStash', function(stashData)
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
    SaveStashMeta(stashData)

    -- Push the new zone to every connected client
    TriggerClientEvent('pulsar-stashcreator:client:AddStash', -1, stashData)

    TriggerClientEvent('ox_lib:notify', src, {
        type        = 'success',
        description = ('Stash "%s" created successfully!'):format(stashData.name),
    })

    print(('[pulsar-stashcreator] %s created stash: %s (type: %s)'):format(
        Player.PlayerData.citizenid, stashId, stashData.type
    ))
end)

--- Handles a player's request to open a stash.
--- Enforces job restrictions, builds the final stash ID depending on type,
--- registers it with qs-inventory for the requesting player, then signals
--- the client to open the inventory UI.
RegisterNetEvent('pulsar-stashcreator:server:OpenStash', function(baseStashId, stashType, lockerNum)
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
    TriggerClientEvent('pulsar-stashcreator:client:OpenStashInventory', src, finalStashId)
end)
