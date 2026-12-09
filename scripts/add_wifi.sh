insmod /lib/modules/6.18.67-mediabox_q7/extra/uwe5621/uwe5622_bsp_sdio.ko
sleep 3
modprobe mac80211 cfg80211
insmod /lib/modules/6.18.67-mediabox_q7/extra/uwe5621/sprdwl_ng.ko
insmod /lib/modules/6.18.67-mediabox_q7/extra/uwe5621/sprdbt_tty.ko
modprobe hci_uart

ls /sys/bus/sdio/devices          # 应出现设备，ID 0x56630001
dmesg | tail -40                  # 无 firmware load failed
ip link                           # 应多出 wlan0
