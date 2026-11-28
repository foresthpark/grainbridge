-- Capture One Scripts menu entry. Opens Grain Bridge on the image selected in Capture One, developed from its raw
-- file (Capture One's white balance is matched; its other edits are not used).
-- Installed by `just install-c1-script` into ~/Library/Scripts/Capture One Scripts/.
open location "grainbridge://open-selected?source=raw"
