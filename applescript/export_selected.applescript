-- Export the first selected variant with a named recipe, using Linear Response.
-- The user's own variant is never edited: we clone it, set the curve on the clone, and export the clone.
-- Processing is asynchronous, so the clone stays until delete_variant.applescript is called
-- after the exported file appears.
-- Optional second argument: headroom in EV. The clone is exported that many stops darker so Capture One keeps
-- highlight detail that a 16-bit export would otherwise clip. The worker adds the light back
-- (its measured exposure rises by the same amount).
-- Usage: osascript export_selected.applescript "spektrafilm proxy" [headroom EV]
-- Result: "<job id>|<image id>|<clone variant id>|<source variant id>", or a string starting with ERROR.
-- If anything fails after the clone exists, the clone is removed and the selection restored before returning ERROR.
on run argv
	set recipeName to item 1 of argv
	set headroomEv to 0
	if (count of argv) > 1 then set headroomEv to (item 2 of argv) as real
	tell application "Capture One"
		set selectedVariants to selected variants
		if (count of selectedVariants) is 0 then return "ERROR: no variant selected"
		set sourceVariant to item 1 of selectedVariants
		set sourceVariantId to id of sourceVariant
		set sourceImage to parent image of sourceVariant
		set imageId to id of sourceImage
		set countBefore to count of variants of sourceImage
		clone variant sourceVariant
		set cloneVariant to last variant of sourceImage
		set cloneVariantId to id of cloneVariant
		if (count of variants of sourceImage) is not (countBefore + 1) then return "ERROR: clone failed"
		try
			set film curve of adjustments of cloneVariant to "Linear Response"
			if headroomEv is not 0 then set exposure of adjustments of cloneVariant to ((exposure of adjustments of cloneVariant) - headroomEv)
			set jobId to process cloneVariant recipe recipeName
		on error errorMessage
			my removeCloneAndRestoreSelection(imageId, cloneVariantId, sourceVariantId)
			return "ERROR: " & errorMessage
		end try
		return jobId & "|" & imageId & "|" & cloneVariantId & "|" & sourceVariantId
	end tell
end run

on removeCloneAndRestoreSelection(imageId, cloneVariantId, sourceVariantId)
	tell application "Capture One"
		set doc to current document
		repeat with im in images of (collection "All Images" of doc)
			if (id of im) is imageId then
				set matches to (variants of im whose id is cloneVariantId)
				if (count of matches) > 0 then delete (item 1 of matches)
				set sources to (variants of im whose id is sourceVariantId)
				if (count of sources) > 0 then
					try
						select doc variant (item 1 of sources)
					end try
				end if
				exit repeat
			end if
		end repeat
	end tell
end removeCloneAndRestoreSelection
