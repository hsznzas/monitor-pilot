#!/bin/zsh
# Run on the MacBook while the monitor shows it. Read-only: changes nothing.
# Prints whether the Dell's fast USB (where its Ethernet chip lives) reached this Mac over Thunderbolt.
echo "== Mac"; sw_vers -productVersion; sysctl -n hw.model
echo "== Thunderbolt"
system_profiler SPThunderboltDataType 2>/dev/null | grep -E "Vendor Name|Device Name|Firmware Version|Status|Speed|Link" | sed 's/^ */  /'
echo "== Monitor USB hubs and speed (2 = slow USB 2, 3+ = fast)"
ioreg -p IOUSB -w0 -l | awk -F'= ' '
  /"USB Product Name"/ {name=$2}
  /"idVendor"/ {vid=$2}
  /"Device Speed"/ {spd=$2}
  /"locationID"/ { if (vid==3034 || vid==7516 || vid==16700) printf "  %-28s vendor %s  speed %s\n", name, vid, spd; vid=""; spd="" }'
echo "== Dell Ethernet chip"
if ioreg -p IOUSB -w0 -l | grep -q '"idProduct" = 33110'; then echo "  Found (0BDA:8156)"; else echo "  Not on this Mac"; fi
echo "== Accessory permission"
echo "  Check System Settings > Privacy & Security > Allow accessories to connect"
