#!/bin/bash
# UNIT=  # For Celsius
UNIT=--fahrenheit  # For normal

echo 'Change with: echo balanced | sudo tee /sys/firmware/acpi/platform_profile # low-power performance'
printf "platform_profile=%s\n" "$(cat /sys/firmware/acpi/platform_profile)"
printf "fan rpm=%s\n" "$(awk '/speed/{print $2}' /proc/acpi/ibm/fan)"
_sensors="$(sensors $UNIT)"
echo "CPU $(nproc):"
echo -e "$_sensors" | awk '/^Core/{print $3}' | sort -n
echo "Storage:"
echo -e "$_sensors" | grep -A1 "^Adapter: PCI adapter" | awk "/^Composite/{print \$2}"
echo "WiFi chip:"
echo -e "$_sensors" | grep -A2 "^iwlwifi" | awk "/^temp/{print \$2}"
