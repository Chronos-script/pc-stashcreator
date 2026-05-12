Config = {}

-- =====================================================================
-- ADMIN COMMAND
-- =====================================================================

-- Command used to open the stash creation panel (without the /)
Config.Command = 'createstash'

-- Command used to open the list of already created stashes (without the /)
Config.StashListCommand = 'stashlist'

-- QBCore groups allowed to use the command (also enforced server-side)
Config.AdminGroups = { 'admin', 'god' }

-- Existing SQL table used by your server for stash metadata.
-- The script will read from this table only when stashes.json is empty.
-- Set to nil/'' to disable DB import.
Config.StashDbTable = 'pulsar_stashcreator_stashes'

-- qs-inventory stash table and column used for delete cleanup.
-- When deleting from /stashlist, rows matching stashId are removed from this table.
Config.InventoryStashTable = 'inventory_stash'
Config.InventoryStashColumn = 'stash'

-- =====================================================================
-- QB-TARGET SETTINGS
-- =====================================================================

-- Interaction radius around each stash
Config.TargetDistance = 2.0

-- Icon shown in the qb-target menu (FontAwesome class)
Config.TargetIcon = 'fas fa-box-open'

-- =====================================================================
-- DEFAULT STASH VALUES
-- =====================================================================

-- Default number of slots when creating a stash
Config.DefaultSlots = 50

-- Default maximum weight (in grams) when creating a stash
Config.DefaultWeight = 100000
