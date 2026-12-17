-- WoW: Forever (codename Camelot) load-time flavor marker.
--
-- Forever's UI/runtime is based on the modern client. Its UI reports
-- WOW_PROJECT_CAMELOT (18), but that value is set by a Blizzard Lua file, so
-- this marker stays the primary signal. This file is intentionally referenced
-- ONLY by the Camelot TOC so Compat.lua gets an unambiguous flavor signal
-- before it classifies the client.
local _, ns = ...

ns.ClientFlavor = ns.ClientFlavor or {}
ns.ClientFlavor.FOREVER = true
ns.ClientFlavor.SOURCE = "Camelot TOC"
