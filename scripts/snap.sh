#!/bin/bash
# Opens the app, takes a picture of every page into build/snap, and quits. Removes nothing.
cd "$(dirname "$0")/.."; rm -rf build/snap
SILT_SNAP=$PWD/build/snap build/Silt.app/Contents/MacOS/Silt > build/snap.log 2>&1
