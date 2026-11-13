-- Delete a clone made by export_selected.applescript.
-- Usage: osascript delete_variant.applescript <image id> <variant id>
-- Safety: refuses to delete when the image has only one variant.
on run argv
	set imageId to item 1 of argv
	set variantId to item 2 of argv
	tell application "Capture One"
		set doc to current document
		repeat with im in images of (collection "All Images" of doc)
			if (id of im) is imageId then
				if (count of variants of im) < 2 then return "ERROR: refusing to delete the only variant"
				set matches to (variants of im whose id is variantId)
				if (count of matches) is 0 then return "ERROR: variant not found"
				delete (item 1 of matches)
				return "ok"
			end if
		end repeat
		return "ERROR: image not found"
	end tell
end run
