# UWE5621DS 固件（不进 Image，随 rootfs 分发到 /lib/firmware/uwe5621ds/）

需要两个文件：

  wcnmodem.bin              主固件（约 947 KB，含 WCNE 头；少了 WCNE 头会握手失败）
  wifi_56630001_3ant.ini    射频校准（文件名中的 56630001 即芯片 ID）

来源：优先从本机原厂安卓固件提取，校准与本板天线一致，比通用发布包更稳：

  /vendor/etc/firmware/        （或 /system/etc/firmware/）

注意：目录名必须与驱动源码里的固件路径宏一致（本板用 uwe5621ds/）；
若实际拉到的驱动用 uwe5622/，请两处同步改，不要混用——混用表现为
"固件下载看似成功、一连 AP 就崩"。

详见 ../drivers-external/README.uwe5621ds.md §4 与 §5 坑二、坑三。
