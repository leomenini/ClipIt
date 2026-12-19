# Re-record docs/demo.gif with vhs (https://github.com/charmbracelet/vhs):
#   VIDEO_URL='https://...' vhs docs/demo.tape
Output docs/demo.gif
Set FontSize 16
Set Width 900
Set Height 200
Set Theme "Dracula"
Hide
Type "cd /tmp && rm -f goal.mp4 && clear"
Enter
Show
Type 'clip "$VIDEO_URL" 0:22 8 goal.mp4'
Sleep 500ms
Enter
Wait /Done:/
Sleep 3s
