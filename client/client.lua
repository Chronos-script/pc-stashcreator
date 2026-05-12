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
                    event = 'pulsar-stashcreator:client:InteractStash',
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
AddEventHandler('pulsar-stashcreator:client:InteractStash', function(data)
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

        TriggerServerEvent('pulsar-stashcreator:server:OpenStash', stash.id, stash.type, num)
    else
        -- Standard and Personal types go straight to the server
        TriggerServerEvent('pulsar-stashcreator:server:OpenStash', stash.id, stash.type, nil)
    end
end)

-- =====================================================================
-- INVENTORY OPEN — CALLED BY SERVER AFTER PERMISSION CHECK
-- =====================================================================

--- Receives the final, resolved stash ID from the server (after the server
--- has registered it with qs-inventory and verified access rights).
--- Fires the qs-inventory events to actually open the UI.
RegisterNetEvent('pulsar-stashcreator:client:OpenStashInventory', function(finalStashId)
    TriggerServerEvent('inventory:server:OpenInventory', 'stash', finalStashId)
    TriggerEvent('inventory:client:SetCurrentStash', finalStashId)
end)

-- =====================================================================
-- STASH LIST LOADING
-- =====================================================================

--- Receives the full stash list from the server on connect and rebuilds
--- all qb-target zones from scratch.
RegisterNetEvent('pulsar-stashcreator:client:LoadStashes', function(stashes)
    -- Clear previous cache and recreate everything
    RegisteredStashes = {}
    for _, stash in pairs(stashes) do
        RegisteredStashes[stash.id] = stash
        CreateStashTargetZone(stash)
    end
end)

--- Receives a single new stash broadcast when an admin creates one at runtime.
--- Adds it to the local cache and spawns the qb-target zone immediately.
RegisterNetEvent('pulsar-stashcreator:client:AddStash', function(stash)
    RegisteredStashes[stash.id] = stash
    CreateStashTargetZone(stash)
end)

--- Removes one stash from local cache and qb-target zone.
--- Called when an admin deletes a stash from the stash list panel.
RegisterNetEvent('pulsar-stashcreator:client:RemoveStash', function(stashId)
    if type(stashId) ~= 'string' or stashId == '' then return end

    local stash = RegisteredStashes[stashId]
    if stash and CreatedZones[stashId] then
        exports['qb-target']:RemoveZone('pcstash_' .. stashId)
        CreatedZones[stashId] = nil
    end

    RegisteredStashes[stashId] = nil
end)

--- Renders an admin-only list of all created stashes in an ox_lib context.
--- The list includes type, slots, weight, job restriction and world coords.
RegisterNetEvent('pulsar-stashcreator:client:ShowStashList', function(stashes)
    if type(stashes) ~= 'table' then return end

    if #stashes == 0 then
        lib.notify({ type = 'inform', description = 'No stash has been created yet.' })
        return
    end

    local options = {}

    for i = 1, #stashes do
        local stash = stashes[i]
        local coords = stash.coords or { x = 0.0, y = 0.0, z = 0.0 }
        local job = (stash.jobRestriction and stash.jobRestriction ~= '') and stash.jobRestriction or 'none'

        options[#options + 1] = {
            title = ('%s (%s)'):format(stash.name or 'Unnamed', stash.type or 'unknown'),
            description = ('ID: %s | Slots: %s | Weight: %s | Job: %s | XYZ: %.2f, %.2f, %.2f')
                :format(
                    tostring(stash.id or 'n/a'),
                    tostring(stash.slots or 'n/a'),
                    tostring(stash.weight or 'n/a'),
                    tostring(job),
                    tonumber(coords.x) or 0.0,
                    tonumber(coords.y) or 0.0,
                    tonumber(coords.z) or 0.0
                ),
            icon = 'box-open',
            onSelect = function()
                local action = lib.inputDialog('Stash actions', {
                    {
                        type = 'select',
                        label = ('Action for %s'):format(stash.name or stash.id),
                        required = true,
                        options = {
                            { value = 'delete', label = 'Delete stash' },
                        },
                    },
                })

                if not action or action[1] ~= 'delete' then return end

                local confirm = lib.alertDialog({
                    header = 'Delete stash',
                    content = ('Do you really want to delete "%s"? This also removes DB row(s).'):format(stash.name or stash.id),
                    centered = true,
                    cancel = true,
                    labels = {
                        confirm = 'Delete',
                        cancel = 'Cancel',
                    },
                })

                if confirm == 'confirm' then
                    TriggerServerEvent('pulsar-stashcreator:server:DeleteStash', stash.id)
                end
            end,
        }
    end

    lib.registerContext({
        id = 'pc_stashcreator_stash_list',
        title = ('Created stashes (%d)'):format(#stashes),
        options = options,
    })

    lib.showContext('pc_stashcreator_stash_list')
end)

-- =====================================================================
-- ADMIN COMMAND — STASH CREATOR PANEL
-- =====================================================================

--- Opens an ox_lib input form for the admin to configure the new stash,
--- then calls the pulsar-advencedcoords export so the admin can click a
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
    lib.notify({ type = 'inform', description = '[E] - On a location in the world to place the stash.' })

    exports['pulsar-advancedcoords']:selectCoords(function(coords)
        if not coords then
            lib.notify({ type = 'error', description = 'Coordinate selection cancelled.' })
            return
        end

        -- ── Step 3: send to server ─────────────────────────────────────
        TriggerServerEvent('pulsar-stashcreator:server:CreateStash', {
            name           = stashName,
            type           = stashType,
            slots          = stashSlots,
            weight         = stashWeight,
            jobRestriction = jobRestriction,
            coords         = { x = coords.x, y = coords.y, z = coords.z },
        })
    end)

end, false)

-- Admin command to list all existing stashes.
RegisterCommand(Config.StashListCommand or 'stashlist', function()
    TriggerServerEvent('pulsar-stashcreator:server:GetStashList')
end, false)

-- =====================================================================
-- RESOURCE INITIALISATION
-- =====================================================================

-- Request the stash list from the server as soon as this resource is ready
AddEventHandler('onClientResourceStart', function(resourceName)
    if resourceName ~= GetCurrentResourceName() then return end
    TriggerServerEvent('pulsar-stashcreator:server:GetStashes')
end)
