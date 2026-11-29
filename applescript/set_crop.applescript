-- Set the crop of the image at a path (its first variant) from fractions of the frame, top-left origin.
-- Used for raw-route results: the helper renders the whole frame, and the source's Capture One crop is put on the
-- result, where it stays adjustable. Capture One's crop is {centerX, centerY, width, height} in pixels with a
-- bottom-left origin, in the image's displayed orientation (checked on a portrait Fuji raw, 2026-11-28).
-- Usage: osascript set_crop.applescript <path> <x> <y> <width> <height>
-- Result: "ok", or a string starting with ERROR.
on run argv
	set targetPath to item 1 of argv
	set fx to (item 2 of argv) as real
	set fy to (item 3 of argv) as real
	set fw to (item 4 of argv) as real
	set fh to (item 5 of argv) as real
	try
		tell application "Capture One"
			tell current document
				set img to my imageAt(it, targetPath)
				set v to first variant of img
				-- The uncropped variant's crop is the full frame (dimensions can be one pixel short).
				set frameWidth to crop width of v
				set frameHeight to crop height of v
				set crop of v to {(fx + fw / 2) * frameWidth, (1 - (fy + fh / 2)) * frameHeight, fw * frameWidth, fh * frameHeight}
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
