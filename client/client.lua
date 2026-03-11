local QBCore = exports['qb-core']:GetCoreObject()

-- Local cache: stash ID → full stash data table
local RegisteredStashes = {}

-- Tracks which qb-target zone IDs have already been created to avoid duplicates
local CreatedZones = {}

-- =====================================================================
-- QB-TARGET ZONE MANAGEMENT
-- =====================================================================

--- Creates (or replaces) a qb-target interaction box at the stash position.
--- The zone passes only the stash ID to the handler; the full data is
--- fetched from RegisteredStashes to avoid large payloads in event options.
---@param stash table  Full stash data entry
local function CreateStashTargetZone(stash)
    local zoneId = 'pcstash_' .. stash.id

    -- Remove previous zone for this stash if it already exists (e.g. on reload)
    if CreatedZones[stash.id] then
        exports['qb-target']:RemoveZone(zoneId)
    end

    exports['qb-target']:AddBoxZone(
        zoneId,
        vector3(stash.coords.x, stash.coords.y, stash.coords.z),
        1.2, 1.2,
        {
            name      = zoneId,
            heading   = 0,
            debugPoly = false,
            minZ      = stash.coords.z - 0.5,
            maxZ      = stash.coords.z + 1.5,
        },
        {
            options = {
                {
                    type  = 'client',
                    event = 'pc-stashcreator:client:InteractStash',
                    icon  = Config.TargetIcon,
                    label = stash.name,
                    -- Pass only the ID; full data looked up from cache
                    stashId = stash.id,
                },
            },
            distance = Config.TargetDistance,
        }
    )

    CreatedZones[stash.id] = true
end

-- =====================================================================
-- STASH INTERACTION HANDLER
-- =====================================================================

--- Triggered by qb-target when a player looks at a stash zone.
--- Handles the three types:
---   standard → direct open request
---   personal → direct open request (server appends citizenid)
---   locker   → prompts for a locker number first (ox_lib input)
AddEventHandler('pc-stashcreator:client:InteractStash', function(data)
    local stash = RegisteredStashes[data.stashId]
    if not stash then return end

    if stash.type == 'locker' then
        -- Ask the player which locker number they want to access
        local result = lib.inputDialog('Locker Access', {
            {
                type     = 'number',
                label    = 'Locker number (1 – 100)',
                min      = 1,
                max      = 100,
                required = true,
            },
        })

        if not result or not result[1] then return end

        local num = math.floor(tonumber(result[1]) or 0)
        if num < 1 or num > 100 then
            lib.notify({ type = 'error', description = 'Invalid locker number.' })
            return
        end

        TriggerServerEvent('pc-stashcreator:server:OpenStash', stash.id, stash.type, num)
    else
        -- Standard and Personal types go straight to the server
        TriggerServerEvent('pc-stashcreator:server:OpenStash', stash.id, stash.type, nil)
    end
end)

-- =====================================================================
-- INVENTORY OPEN — CALLED BY SERVER AFTER PERMISSION CHECK
-- =====================================================================

--- Receives the final, resolved stash ID from the server (after the server
--- has registered it with qs-inventory and verified access rights).
--- Fires the qs-inventory events to actually open the UI.
RegisterNetEvent('pc-stashcreator:client:OpenStashInventory', function(finalStashId)
    TriggerServerEvent('inventory:server:OpenInventory', 'stash', finalStashId)
    TriggerEvent('inventory:client:SetCurrentStash', finalStashId)
end)

-- =====================================================================
-- STASH LIST LOADING
-- =====================================================================

--- Receives the full stash list from the server on connect and rebuilds
--- all qb-target zones from scratch.
RegisterNetEvent('pc-stashcreator:client:LoadStashes', function(stashes)
    -- Clear previous cache and recreate everything
    RegisteredStashes = {}
    for _, stash in pairs(stashes) do
        RegisteredStashes[stash.id] = stash
        CreateStashTargetZone(stash)
    end
end)

--- Receives a single new stash broadcast when an admin creates one at runtime.
--- Adds it to the local cache and spawns the qb-target zone immediately.
RegisterNetEvent('pc-stashcreator:client:AddStash', function(stash)
    RegisteredStashes[stash.id] = stash
    CreateStashTargetZone(stash)
end)

-- =====================================================================
-- ADMIN COMMAND — STASH CREATOR PANEL
-- =====================================================================

--- Opens an ox_lib input form for the admin to configure the new stash,
--- then calls the pc-advencedcoords export so the admin can click a
--- position in the world. The collected data is sent to the server.
RegisterCommand(Config.Command, function()

    -- ── Step 1: stash configuration form ──────────────────────────────
    local input = lib.inputDialog('Create New Stash', {
        {
            type        = 'input',
            label       = 'Stash Name',
            placeholder = 'e.g. Police Armory',
            required    = true,
            min         = 3,
            max         = 50,
        },
        {
            type    = 'select',
            label   = 'Stash Type',
            options = {
                { value = 'standard', label = 'Standard  – shared by everyone' },
                { value = 'personal', label = 'Personal  – one stash per player' },
                { value = 'locker',   label = 'Locker    – numbered slots 1-100' },
            },
            required = true,
        },
        {
            type     = 'number',
            label    = 'Number of Slots',
            default  = Config.DefaultSlots,
            min      = 1,
            max      = 500,
            required = true,
        },
        {
            type     = 'number',
            label    = 'Max Weight (grams)',
            default  = Config.DefaultWeight,
            min      = 100,
            required = true,
        },
        {
            type        = 'input',
            label       = 'Job Restriction (leave empty for none)',
            placeholder = 'e.g. police',
        },
    })

    if not input then return end  -- admin cancelled

    local stashName      = input[1]
    local stashType      = input[2]
    local stashSlots     = math.floor(tonumber(input[3]) or Config.DefaultSlots)
    local stashWeight    = math.floor(tonumber(input[4]) or Config.DefaultWeight)
    local jobRestriction = (input[5] and input[5] ~= '') and input[5] or nil

    -- ── Step 2: world coordinate picker ───────────────────────────────
    lib.notify({ type = 'inform', description = 'Click on a location in the world to place the stash.' })

    exports['pc-advencedcoords']:selectCoords(function(coords)
        if not coords then
            lib.notify({ type = 'error', description = 'Coordinate selection cancelled.' })
            return
        end

        -- ── Step 3: send to server ─────────────────────────────────────
        TriggerServerEvent('pc-stashcreator:server:CreateStash', {
            name           = stashName,
            type           = stashType,
            slots          = stashSlots,
            weight         = stashWeight,
            jobRestriction = jobRestriction,
            coords         = { x = coords.x, y = coords.y, z = coords.z },
        })
    end)

end, false)

-- =====================================================================
-- RESOURCE INITIALISATION
-- =====================================================================

-- Request the stash list from the server as soon as this resource is ready
AddEventHandler('onClientResourceStart', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    TriggerServerEvent('pc-stashcreator:server:GetStashes')
end)
