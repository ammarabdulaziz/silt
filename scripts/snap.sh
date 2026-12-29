#!/bin/bash
# Opens the app, takes a picture of every page into build/snap, and quits. Removes nothing.
# SILT_LOOK=light or dark picks the look.
# With SILT_PHONE set to a phone's serial number it pictures the phone's pages instead, into build/snap-<serial>.
cd "$(dirname "$0")/.."; OUT=$PWD/build/snap${SILT_PHONE:+-$SILT_PHONE}; rm -rf "$OUT"
SILT_SNAP=$OUT build/Silt.app/Contents/MacOS/Silt > "$OUT.log" 2>&1
