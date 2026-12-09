#apt install unzip zip tar -y

cd /home

rm -rf ./out
rm -rf ./modules

#unzip -o gk6323v100c-mediabox-q7_6.18.zip
tar zxvfp gk6323v100c-6.18.67-mediabox_q7.tar.gz

rm -rf /usr/lib/modules/*
cp -rfp /home/modules/lib/modules/*  /usr/lib/modules/

dd if=/dev/mmcblk0p4 of=kernel.bak.img bs=1M conv=fsync

dd if=kernel.img of=/dev/mmcblk0p4 bs=1M conv=fsync

rm -rf ./out
rm -rf ./modules


sync