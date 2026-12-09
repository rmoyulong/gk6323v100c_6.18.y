insmod uwe5621_bsp_sdio.ko
sleep 3

modprobe mac80211 cfg80211
insmod sprdwl_ng.ko
insmod sprdbt_tty.ko

modprobe hci_uart
  
# 1) 总线应能枚举到 SDIO func（芯片 ID 期望 0x56630001）
ls /sys/bus/sdio/devices
dmesg | grep -i mmc1

# 2) 按 §6 的时序装载三个 ko，再看固件与 wlan0
dmesg | grep -iE "uwe|sprd|wcn|firmware"   # 期望 chipid: 0x56630001、sdiohal:probe ok、注册 wlan0

# 3) 蓝牙
hciconfig

# 4) 联网
ip link set wlan0 up
#wpa_supplicant -i wlan0 -c /etc/wpa_supplicant.conf