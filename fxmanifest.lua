fx_version 'cerulean'
game 'gta5'

author 'Pulsar'
description 'Stash Creator Script'
version '1.0.0'

lua54 'yes'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
}

client_scripts {
    'client/client.lua',
}

server_scripts {
    'server/server.lua',
}

dependencies {
    'qs-inventory',
    'ox_lib',
    'qb-target',
    'pulsar-advancedcoords',
}
