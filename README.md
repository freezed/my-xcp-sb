# my XCP-ng sandbox

Some code related to [XCP-ng](https://docs.xcp-ng.org/).

1. A [`xe` (XAPI CLI) wrapper](utils/xapi_wrap.sh))
1. `QCOW` image, [minimal tutorial](tuto/qcow-minimal.md)
	* TODO: Decline the tuto using a file system to write data
	* TODO: check relation between number of `block-copy` co-routine and [data splitting](tuto/qcow-minimal.md#7-fusion-de-snap_2-dans-init_0) with `qemu-img commit`
1. [`VHD` tutorial](tuto/vhd-minimal.md)
