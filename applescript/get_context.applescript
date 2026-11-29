-- Read-only: report Capture One's version, document, and selected variants.
-- Result is plain "key: value" lines for the app to parse.
-- Usage: osascript get_context.applescript [path]. With a path, the image at that path (its first variant) is
-- reported as the only selected one, without changing the selection (Edit With, EditWith.swift).
on run argv
tell application "Capture One"
	set report to "app_version: " & (app version) & linefeed
	if (count of documents) is 0 then return report & "no_document: true" & linefeed
	set doc to current document
	set report to report & "document_name: " & (name of doc) & linefeed
	set report to report & "document_kind: " & ((kind of doc) as text) & linefeed
	try
		set report to report & "document_path: " & (POSIX path of (path of doc as alias)) & linefeed
	on error
		set report to report & "document_path: (unavailable)" & linefeed
	end try
	try
		set report to report & "captures_folder: " & (POSIX path of (captures of doc as alias)) & linefeed
	end try
	if (count of argv) > 0 then
		set selectedVariants to {first variant of my imageAt(doc, item 1 of argv)}
	else
		set selectedVariants to selected variants
	end if
	set report to report & "selected_count: " & (count of selectedVariants) & linefeed
	repeat with v in selectedVariants
		set img to parent image of v
		set report to report & "variant: " & (name of v) & linefeed
		set report to report & "  variant_id: " & (id of v) & linefeed
		set report to report & "  image_path: " & (path of img) & linefeed
		set dims to dimensions of img
		set report to report & "  image_dimensions: " & ((item 1 of dims) as text) & "x" & ((item 2 of dims) as text) & linefeed
		try
			set report to report & "  crop_size: " & ((crop width of v) as text) & "x" & ((crop height of v) as text) & linefeed
			set report to report & "  crop: " & ((crop centerX of v) as text) & "," & ((crop centerY of v) as text) & "," & ((crop width of v) as text) & "," & ((crop height of v) as text) & linefeed
		end try
		try
			set report to report & "  film_curve: " & (film curve of adjustments of v) & linefeed
		end try
	end repeat
	return report
end tell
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
