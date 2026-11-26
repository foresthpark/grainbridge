-- Import one file into the current document (used for catalogs; sessions pick files up from their Capture folder).
-- Result: the path of the imported image. If Capture One copied the file into the library this differs from the
-- path given, and the caller may delete its own copy. "UNKNOWN" if the image did not show up in time.
-- Usage: osascript import_file.applescript /path/to/file.tif
-- Capture One only accepts text paths here, not file objects.
on run argv
	set filePath to item 1 of argv
	set fileName to do shell script "basename " & quoted form of filePath
	tell application "Capture One"
		set doc to current document
		import doc source {filePath}
		repeat 40 times
			delay 0.5
			repeat with im in images of (collection "All Images" of doc)
				if (name of im) is fileName then return path of im
			end repeat
		end repeat
	end tell
	return "UNKNOWN"
end run
