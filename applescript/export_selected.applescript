-- Export the first selected variant with a named recipe, using Linear Response.
-- The user's own variant is never edited: we clone it, set the curve on the clone, and export the clone.
-- Processing is asynchronous, so the clone stays until delete_variant.applescript is called
-- after the exported file appears.
-- Usage: osascript export_selected.applescript "spektrafilm proxy"
-- Result: "<job id>|<image id>|<clone variant id>", or a string starting with ERROR.
on run argv
	set recipeName to item 1 of argv
	tell application "Capture One"
		set selectedVariants to selected variants
		if (count of selectedVariants) is 0 then return "ERROR: no variant selected"
		set sourceVariant to item 1 of selectedVariants
		set sourceImage to parent image of sourceVariant
		set countBefore to count of variants of sourceImage
		clone variant sourceVariant
		set cloneVariant to last variant of sourceImage
		if (count of variants of sourceImage) is not (countBefore + 1) then return "ERROR: clone failed"
		set film curve of adjustments of cloneVariant to "Linear Response"
		set jobId to process cloneVariant recipe recipeName
		return jobId & "|" & (id of sourceImage) & "|" & (id of cloneVariant)
	end tell
end run
