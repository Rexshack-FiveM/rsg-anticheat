fx_version 'cerulean'
game 'gta5'
name 'rsg-anticheat'
author 'RexShack'
version '1.2.0'
repository 'https://github.com/Rexshack-FiveM/rsg-anticheat'
description 'RSG anti-cheat for FiveM for GTA V Enhanced: server-side checks, event filtering, strikes, kicks and bans'
shared_scripts { '@rsg-core/shared/locale.lua', 'shared/config.lua' }
server_scripts { '@oxmysql/lib/MySQL.lua', 'server/main.lua' }
files { 'locales/*.json' }
dependencies { 'rsg-core', 'oxmysql' }
