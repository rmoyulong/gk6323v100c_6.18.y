cd /home

rm -rf ./out
rm -rf ./modules

unzip -o gk6323v100c-mediabox-q7-6.18.zip
tar zxvfp gk6323v100c-mediabox-q7-6.18.67-mediabox-q7+.tar.gz

rm -rf /usr/lib/modules/*
cp -rfp /home/modules/lib/modules/*  /usr/lib/modules/

dd if=/dev/mmcblk0p15 of=boot.bak.img bs=1M conv=fsync
dd if=/dev/mmcblk0p10 of=dtbo.bak.img bs=1M conv=fsync

dd if=boot.img of=/dev/mmcblk0p15 bs=1M conv=fsync
dd if=gk6323v100c-mediabox-q7.dtb of=/dev/mmcblk0p10 bs=1K conv=fsync
dd if=/dev/mmcblk0p10 of=dtbo.new.img bs=1M conv=fsync

sync