cd /home
rm /etc/netplan/*.yaml
rm /etc/netplan/*.yml

cp ./netplan/q7*.yaml /etc/netplan/
find /etc/netplan -maxdepth 1 -name '*.yaml' -exec chmod 600 {} +

netplan try

