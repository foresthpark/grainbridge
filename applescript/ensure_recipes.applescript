-- Create the "spektrafilm proxy" and "spektrafilm full" recipes in the current
-- document if they do not exist yet, set them up, and read every setting back.
-- Capture One silently ignores invalid values, so the read-back is what proves a setting took.
-- Recipes live per document, so run this on every open.
-- Usage: osascript ensure_recipes.applescript /path/to/export/folder [full]
-- With "full", only the full recipe is set up (the native app exports once at full resolution).
-- Result: "ok", or lines starting with "MISMATCH".
on run argv
	set exportFolder to POSIX file (item 1 of argv)
	set problems to ""
	tell application "Capture One"
		set doc to current document
	end tell
	if (count of argv) < 2 or (item 2 of argv) is not "full" then
		set problems to problems & my ensureRecipe(doc, "spektrafilm proxy", true, exportFolder)
	end if
	set problems to problems & my ensureRecipe(doc, "spektrafilm full", false, exportFolder)
	if problems is "" then return "ok"
	return problems
end run

on ensureRecipe(doc, recipeName, isProxy, exportFolder)
	set problems to ""
	tell application "Capture One"
		if not (exists recipe recipeName of doc) then
			make new recipe at doc with properties {name:recipeName}
		end if
		set r to recipe recipeName of doc
		set output format of r to TIFF
		set bits of r to 16
		set TIFF compression of r to Uncompressed
		-- "ProPhoto RGB" is rejected; the name Capture One accepts is "ProPhoto".
		set color profile of r to "ProPhoto"
		-- Older installations may only list macOS's equivalent ROMM RGB profile.
		if (color profile of r) is not "ProPhoto" then set color profile of r to "ROMM RGB"
		-- Processing the variant as TIFF applies its adjustments. Older Capture One
		-- versions do not expose a recipe property named "include adjustments".
		set sharpening of r to disable all
		-- Each export uses a new folder, so no existing-file policy is needed.
		-- Older Capture One versions cannot compile the "existing files" setter.
		if isProxy then
			set scaling method of r to Long_Edge
			set scaling unit of r to pixels
			set primary scaling value of r to 2000
			set upscale of r to false
		else
			set scaling method of r to Fixed
			set scaling unit of r to percent
			set primary scaling value of r to 100
		end if
		-- The folder first: Capture One keeps "output location" when the type is set before a valid folder (2026-11-28).
		set root folder location of r to exportFolder
		set root folder type of r to custom location
		set output sub folder of r to ""

		if (output format of r as text) is not "TIFF" then set problems to problems & "MISMATCH " & recipeName & " format" & linefeed
		if bits of r is not 16 then set problems to problems & "MISMATCH " & recipeName & " bits" & linefeed
		if (TIFF compression of r as text) is not "Uncompressed" then set problems to problems & "MISMATCH " & recipeName & " compression" & linefeed
		set appliedProfile to color profile of r
		if appliedProfile is not "ProPhoto" and appliedProfile is not "ROMM RGB" then set problems to problems & "MISMATCH " & recipeName & " profile=" & appliedProfile & linefeed
		if (root folder type of r as text) is not "custom location" then set problems to problems & "MISMATCH " & recipeName & " root type=" & (root folder type of r as text) & linefeed
		if isProxy and (primary scaling value of r) is not 2000.0 then set problems to problems & "MISMATCH " & recipeName & " scaling" & linefeed
	end tell
	return problems
end ensureRecipe
