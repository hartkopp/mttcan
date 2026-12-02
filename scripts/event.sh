#!/bin/sh
# Back to event-driven operation with the default configuration.

. "$(dirname "$0")/common.sh"

down
reset_config
up_peer
up_peak
up
show
