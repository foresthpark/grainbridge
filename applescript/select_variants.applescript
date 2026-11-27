-- Select exactly these variants (by id) in the current collection, replacing the selection.
-- `select` adds to the selection, so the current selection is deselected first.
-- Usage: osascript select_variants.applescript <variant id> [<variant id> ...]
-- Result: "ok", or a string starting with ERROR.
on run argv
	tell application "Capture One"
		set doc to current document
		set current to selected variants
		if (count of current) > 0 then deselect doc variants current
		set found to 0
		repeat with targetId in argv
			set matches to (variants of (current collection of doc) whose id is (targetId as text))
			if (count of matches) > 0 then
				select doc variant (item 1 of matches)
				set found to found + 1
			end if
		end repeat
		if found is 0 then return "ERROR: none of the images are in the current collection"
		return "ok"
	end tell
end run
