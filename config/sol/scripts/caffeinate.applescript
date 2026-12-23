# name: Caffeinate
# icon: ☕️
# One command per duration, as Sol leaves an AppleScript dialog without keyboard
# navigation.
display notification (do shell script quoted form of (POSIX path of (path to home folder) & ".local/bin/caffeine") & " on") with title "Caffeinate"
