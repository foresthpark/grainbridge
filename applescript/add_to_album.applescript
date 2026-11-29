-- Add the image at a path (its first variant) to the document's top-level "Grain Bridge" album, made if missing,
-- so every result made through an import or the session folder is in one place (Forest, 2026-11-29).
-- Edit With results stay in their original's collection and are added too.
-- Usage: osascript add_to_album.applescript <path>
-- Result: "ok", or a string starting with ERROR.
on run argv
	set targetPath to item 1 of argv
	try
		tell application "Capture One"
			tell current document
				set existing to (collections whose name is "Grain Bridge" and kind is album)
				if (count of existing) is 0 then
					set resultsAlbum to make new collection with properties {name:"Grain Bridge", kind:album}
				else
					set resultsAlbum to item 1 of existing
				end if
				set v to first variant of my imageAt(it, targetPath)
				add inside resultsAlbum variants {v}
			end tell
		end tell
		return "ok"
	on error message
		return "ERROR: " & message
	end try
end run

-- The image at a path: in the current collection, else in a catalog's All Images. A document's own `images`
-- are only the current collection's (checked 2026-11-29).
on imageAt(doc, targetPath)
	tell application "Capture One"
		set found to (images of doc whose path is targetPath)
		if (count of found) is 0 then
			try
				set found to (images of collection "All Images" of doc whose path is targetPath)
			end try
		end if
		if (count of found) is 0 then error "Capture One has no image at " & targetPath
		return item 1 of found
	end tell
end imageAt
