-- Import one file into the current document (used for catalogs; sessions pick files up from their Capture folder).
-- Result: the path of the imported image. If Capture One copied the file into the library this differs from the
-- path given, and the caller may delete its own copy. "UNKNOWN" if the image did not show up in time.
-- Usage: osascript import_file.applescript /path/to/file.tif
-- Capture One only accepts text paths here, not file objects.
-- The import switches to a new import collection with nothing selected, so the collection and variant
-- open before it are restored. A variant can only be selected inside a collection that holds it.
on run argv
	set filePath to item 1 of argv
	set fileName to do shell script "basename " & quoted form of filePath
	tell application "Capture One"
		set doc to current document
		set previousCollection to current collection of doc
		set previousSelection to selected variants
		import doc source {filePath}
		repeat 40 times
			delay 0.5
			-- One `whose` query: looping the images costs an Apple event each (minutes in a 15k-image catalog).
			set found to (images of collection "All Images" of doc whose name is fileName)
			if (count of found) > 0 then
				my reselect(doc, previousCollection, previousSelection)
				return path of (item 1 of found)
			end if
		end repeat
		my reselect(doc, previousCollection, previousSelection)
	end tell
	return "UNKNOWN"
end run

on reselect(doc, previousCollection, previousSelection)
	tell application "Capture One"
		try
			set current collection of doc to previousCollection
		end try
		if (count of previousSelection) is 0 then return
		try
			select doc variant (item 1 of previousSelection)
		end try
	end tell
end reselect
