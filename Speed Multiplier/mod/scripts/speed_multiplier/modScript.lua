-- Runs when the mod is mounted. Marking the extensions "manual" makes the mod manager load them right after the
-- modScripts run and keeps them loaded across map changes.
setExtensionUnloadMode("sharedModMenu", "manual")   -- the controller Mod Menu (shared with other mods)
setExtensionUnloadMode("speedMultiplier", "manual")
