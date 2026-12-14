-- Lays out the installer window of a mounted, writable My Mac disk image.
--   osascript scripts/dmg/layout.applescript <mount point>
-- Icon centres must match background.swift.
on run argv
  set mnt to item 1 of argv
  set bg to (POSIX file (mnt & "/.background/background.tiff")) as alias
  set root to (POSIX file mnt) as alias
  tell application "Finder"
    set d to item root
    open d
    set win to container window of d
    set current view of win to icon view
    set toolbar visible of win to false
    set statusbar visible of win to false
    set pathbar visible of win to false
    set sidebar width of win to 0
    set bounds of win to {200, 120, 840, 548}
    set opts to icon view options of win
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set label position of opts to bottom
    set shows item info of opts to false
    set shows icon preview of opts to true
    set background picture of opts to bg
    set position of item "My Mac.app" of d to {170, 200}
    set position of item "Applications" of d to {470, 200}
    update d without registering applications
    delay 1
    close win
  end tell
end run
