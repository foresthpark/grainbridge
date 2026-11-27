-- Make a session list a file just written into one of its folders. Capture One does not always notice
-- files added from outside, and `synchronize` refuses session favorites, but browsing the folder indexes it.
-- The collection and selection open before are restored.
-- Usage: osascript show_in_session.applescript /path/to/session/Capture/file.tif
-- Result: "ok", or "UNKNOWN" if the image did not show up in time.
on run argv
	set filePath to item 1 of argv
	set folderPath to do shell script "dirname " & quoted form of filePath
	set fileName to do shell script "basename " & quoted form of filePath
	set found to false
	tell application "Capture One"
		set doc to current document
		set previousCollection to current collection of doc
		set previousSelection to selected variants
		browse doc to path folderPath
		repeat 40 times
			if (count of (images of (collection "All Images" of doc) whose name is fileName)) > 0 then
				set found to true
				exit repeat
			end if
			delay 0.5
		end repeat
		set current collection of doc to previousCollection
		if (count of previousSelection) > 0 then select doc variants previousSelection
	end tell
	if found then return "ok"
	return "UNKNOWN"
end run
