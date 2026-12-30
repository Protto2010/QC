# Example qc project. Delete this file once you have your own:
#   rm ~/.config/qc/projects/example.qc
# Format: run `qc guide`.
title = Example: this computer
description = Safe demo commands. Make your own with qc new.

[Disk space]
df -h

[Memory]
if command -v free >/dev/null 2>&1; then free -h; else vm_stat; fi

[Busiest processes]
ps aux | sort -nrk 3 | head -10

[Uptime and load]
uptime
