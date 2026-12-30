# A template for a Minecraft server run with systemd on Linux.
# Copy it to ~/.config/qc/projects/, then change the names and paths.
#   cp minecraft-server.qc ~/.config/qc/projects/skybound.qc
title = Skybound server
dir = ~/servers/skybound
description = NeoForge 1.21.1 server

[Restart server]
sudo systemctl restart skybound

[Server status]
systemctl status skybound --no-pager

[Follow the log]
journalctl -u skybound -f

[Back up the world]
tar -czf "backups/world-$(date +%Y%m%d-%H%M).tar.gz" world

[!Stop server]
sudo systemctl stop skybound
