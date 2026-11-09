# openbdk-node.sh — a node image booted with node.mode=usb on a LUKS data partition: unlock it, then the node comes up
if [ "$(id -u)" -eq 0 ] && [ -s /run/openbdk-node.pending ]; then
    _p=$(cat /run/openbdk-node.pending); rm -f /run/openbdk-node.pending
    echo "openBDK: unlock the data partition for ${_p%% *}"
    # shellcheck disable=SC2086
    /usr/local/sbin/openbdk-node up $_p
    unset _p
fi
