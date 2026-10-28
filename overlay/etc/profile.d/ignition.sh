# Ignition: ignition=choose on the kernel line opens the chooser at root's first console login
if [ "$(id -u)" -eq 0 ] && [ -f /run/ignition.choose ] && [ -t 0 ]; then
    _key=$(cat /run/ignition.choose); rm -f /run/ignition.choose
    echo "Ignition: the key is ${_key}"
    bash "${_key}/ignition.sh" 2>&1 | tee -a /var/log/ignition.log
    unset _key
fi
