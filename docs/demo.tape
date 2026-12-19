# Re-record docs/demo.gif with vhs (https://github.com/charmbracelet/vhs).
# Run it from the repository root, with VIDEO_URL set to a video you are
# allowed to download:
#
#   VIDEO_URL='https://...' vhs docs/demo.tape
#
# It records this repository's bin/clip, in an empty temporary folder, with a
# plain prompt (no user name, host or home folder in the GIF).

Output docs/demo.gif

Set Shell bash
Set FontSize 16
Set Width 900
Set Height 210
Set Padding 20
Set WindowBar Colorful
Set BorderRadius 8
Set Margin 0
Set Theme "Dracula"
Set TypingSpeed 45ms

Hide
Type `export PATH="$PWD/bin:$PATH" PS1='\[\e[32m\]$\[\e[0m\] '; cd "$(mktemp -d)"; clear`
Enter
Sleep 500ms
Show

Sleep 500ms
Type `clip "$VIDEO_URL" 0:22 8 goal.mp4`
Sleep 700ms
Enter
Wait+Screen@120s /Done:/
Sleep 4s

Hide
Type `rm -f goal.mp4; cd /; rmdir "$OLDPWD"`
Enter
