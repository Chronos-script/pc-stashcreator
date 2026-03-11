Config = {}

-- =====================================================================
-- ADMIN COMMAND
-- =====================================================================

-- Command used to open the stash creation panel (without the /)
Config.Command = 'createstash'

-- QBCore groups allowed to use the command (also enforced server-side)
Config.AdminGroups = { 'admin', 'god' }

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
