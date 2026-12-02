# Tutoriel VHD

Basé sur QEMU 10 (la version dans Debian 13) et [`qemu-nbd`](https://www.qemu.org/docs/master/tools/qemu-nbd.html).

Le format VHD s'appelle **`vpc`** dans `qemu-img` (et dans le XML libvirt).


## Fonctionnement

VHD est le format natif de l'hyperviseur Microsoft (Hyper-V).

- Métadonnées en **un seul footer à la fin du fichier** : taille virtuelle, taille physique, géométrie, bitmap des blocs alloués.
- Deux modes d'allocation, choisis à la création : **`dynamic`** (défaut, le fichier grossit au fur et à mesure des écritures) ou **`fixed`** (alloué d'avance).
- Taille virtuelle max : **2040 GiB** (limite de format ; le VHDX monte à 64 TiB).
- Pas de snapshots internes, pas de backing files (les VHD "diff" d'Hyper-V ne sont pas manipulés par `qemu-img`).


### Manipulation basique


#### 0. Preparation

```console
user@laptop:~$ sudo apt update && sudo apt install qemu-utils libvirt-daemon-system libvirt-clients wdiff
user@laptop:~$ sudo usermod --append --groups libvirt ${USER}
user@laptop:~$ ls --format=long /dev/kvm
user@laptop:~$ W_DIR="/home/${USER}/qsb"
user@laptop:~$ mkdir --parent ${W_DIR} && cd ${W_DIR}
user@laptop:~/qsb $ MARK_IDS=(A B 0)
user@laptop:~/qsb $ sudo modprobe nbd
```


#### 1. Image initiale (`init_0`)

```console
user@laptop:~/qsb $ qemu-img create --format vpc bravo-init_0.vhd 1G
Formatting 'bravo-init_0.vhd', fmt=vpc size=1073741824

user@laptop:~/qsb $ qemu-img map bravo-init_0.vhd
Offset          Length          Mapped to       File

user@laptop:~/qsb $ qemu-img info bravo-init_0.vhd
image: bravo-init_0.vhd
file format: vpc
virtual size: 1 GiB (1073995776 bytes)
disk size: 9 KiB
cluster_size: 2097152
Child node '/file':
    filename: bravo-init_0.vhd
    protocol type: file
    file length: 4.5 KiB (4608 bytes)
    disk size: 9 KiB

user@laptop:~/qsb $ dd if=/dev/urandom of=bravo-mark_A bs=1M count=12 status=none
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 bravo-init_0.vhd
user@laptop:~/qsb $ sudo dd if=bravo-mark_A of=/dev/nbd0 bs=1M count=12 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
  /dev/nbd0 disconnected

user@laptop:~/qsb $ qemu-img map bravo-init_0.vhd
Offset          Length          Mapped to       File
0               0x200000        0x1200          bravo-init_0.vhd
0x200000        0x200000        0x201400        bravo-init_0.vhd
0x400000        0x200000        0x401600        bravo-init_0.vhd
0x600000        0x200000        0x601800        bravo-init_0.vhd
0x800000        0x200000        0x801a00        bravo-init_0.vhd
0xa00000        0x200000        0xa01c00        bravo-init_0.vhd

user@laptop:~/qsb $ qemu-img info bravo-init_0.vhd
image: bravo-init_0.vhd
file format: vpc
virtual size: 1 GiB (1073995776 bytes)
disk size: 12 MiB
cluster_size: 2097152
Child node '/file':
    filename: bravo-init_0.vhd
    protocol type: file
    file length: 12 MiB (12590592 bytes)
    disk size: 12 MiB
```


#### 2. Copie d’image : `cp` vs. `convert`

Pas de snapshot possible avec VHD, mais le format est « autonome », on peut copier les imaqes.

Deux méthodes possibles : copie du fichier (`cp`) ou conversion `qemu-img convert`.

| Critère                         | `cp`          | `qemu-img convert`          |
|---------------------------------|---------------|---------------------|
| Contenu logique                 | identique     | identique                   |
| Blocs alloués (métadonnées VHD) | identique     | que des données non nulles  |
| UUID / timestamp footer         | identique     | régénérés                   |
| Ordre physique des blocs        | identique     | réécrit en séquence         |

```console
user@laptop:~/qsb $ cp bravo-init_0.vhd bravo-snap_1-copy.vhd
user@laptop:~/qsb $ qemu-img convert --output-format=vpc bravo-init_0.vhd bravo-snap_1-conv.vhd
user@laptop:~/qsb $ qemu-img compare bravo-init_0.vhd bravo-snap_1-copy.vhd
Images are identical.

user@laptop:~/qsb $ qemu-img compare bravo-init_0.vhd bravo-snap_1-conv.vhd
Images are identical.

user@laptop:~/qsb $ du --bytes bravo-snap_1-conv.vhd bravo-snap_1-copy.vhd bravo-init_0.vhd
12590592  bravo-snap_1-conv.vhd
12590592  bravo-snap_1-copy.vhd
12590592  bravo-init_0.vhd
```

Les images sont _identiques_.

Exception faite du timestamp et de l’UUID de l’image _convertie_.

```console
user@laptop:~/qsb $ for f in bravo-snap_1-copy.vhd bravo-snap_1-conv.vhd; do
  echo "== $f"
  printf 'timestamp: '
  od --format=x4 --endian=big --read-bytes=4 --skip=24 "$f"
  printf 'uuid:      '
  od --format=x4 --endian=big --read-bytes=16 --skip=68 "$f"
done
== bravo-snap_1-copy.vhd
timestamp: 0000030 32b406f1
0000034
uuid:      0000104 afc5bffb 20434eca 851b77ad 79ead616
0000124
== bravo-snap_1-conv.vhd
timestamp: 0000030 32b40779
0000034
uuid:      0000104 3b4f5884 e3474c76 bc77bdff a52f3ab6
0000124
```


#### 4. Fragmentation de données

On repart sur une image initiale (`charly-init_0`).

On y ajoute y 2 blocs de donnée de 12MiB, un au contenu aléatoire et un autre avec uniquement des zéros.

Puis on observe la difference entre une copie et une conversion (`convert`).

```console
user@laptop:~/qsb $ cp bravo-init_0.vhd charly-init_0.vhd
user@laptop:~/qsb $ cp bravo-mark_A charly-mark_A
user@laptop:~/qsb $ dd if=/dev/zero of=charly-mark_0 bs=1M count=12 status=none
user@laptop:~/qsb $ dd if=/dev/urandom of=charly-mark_B bs=1M count=12 status=none
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 charly-init_0.vhd
user@laptop:~/qsb $ sudo dd if=charly-mark_0 of=/dev/nbd0 bs=1M count=12 seek=12 status=none
user@laptop:~/qsb $ sudo dd if=charly-mark_B of=/dev/nbd0 bs=1M count=12 seek=24 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ cp charly-init_0.vhd charly-snap_1-copy.vhd
user@laptop:~/qsb $ qemu-img convert --output-format=vpc charly-init_0.vhd charly-snap_1-conv.vhd

user@laptop:~/qsb $ qemu-img compare charly-init_0.vhd charly-snap_1-copy.vhd
Images are identical.

user@laptop:~/qsb $ qemu-img compare charly-init_0.vhd charly-snap_1-conv.vhd
Images are identical.

user@laptop:~/qsb $ for f in charly-snap_1-copy.vhd charly-snap_1-conv.vhd; do
  echo "== $f"
  printf 'timestamp: '
  od --format=x4 --endian=big --read-bytes=4 --skip=24 "$f"
  printf 'uuid:      '
  od --format=x4 --endian=big --read-bytes=16 --skip=68 "$f"
done
== charly-snap_1-copy.vhd
timestamp: 0000030 32b2bd67
0000034
uuid:      0000104 44e01c36 bc7741a2 8dfacc1e 55bb3503
0000124
== charly-snap_1-conv.vhd
timestamp: 0000030 32b3c954
0000034
uuid:      0000104 ed4560ea 74254eb0 8aadcf41 ab2937cf
0000124
```

Sur le plan logique les images restent identiques, exception de l’UUID et du _timestamp_ mis à jour dans la version convertie.

Du point de vue _physique_, il y a bien des différences :

```console
user@laptop:~$ du --bytes charly-snap_1-copy.vhd charly-snap_1-conv.vhd
37762560  charly-snap_1-copy.vhd
25176576  charly-snap_1-conv.vhd

user@laptop:~$ wdiff <(qemu-img map charly-snap_1-copy.vhd) <(qemu-img map charly-snap_1-conv.vhd)
Offset          Length          Mapped to       File
0               0x200000        0x1200          [-charly-snap_1-copy.vhd-]          {+charly-snap_1-conv.vhd+}
0x200000        0x200000        0x201400        [-charly-snap_1-copy.vhd-]        {+charly-snap_1-conv.vhd+}
0x400000        0x200000        0x401600        [-charly-snap_1-copy.vhd-]        {+charly-snap_1-conv.vhd+}
0x600000        0x200000        0x601800        [-charly-snap_1-copy.vhd-]        {+charly-snap_1-conv.vhd+}
0x800000        0x200000        0x801a00        [-charly-snap_1-copy.vhd-]        {+charly-snap_1-conv.vhd+}
0xa00000        0x200000        0xa01c00        [-charly-snap_1-copy.vhd
0xc00000        0x200000        0xc01e00        charly-snap_1-copy.vhd
0xe00000        0x200000        0xe02000        charly-snap_1-copy.vhd
0x1000000       0x200000        0x1002200       charly-snap_1-copy.vhd
0x1200000       0x200000        0x1202400       charly-snap_1-copy.vhd
0x1400000       0x200000        0x1402600       charly-snap_1-copy.vhd
0x1600000       0x200000        0x1602800       charly-snap_1-copy.vhd-]        {+charly-snap_1-conv.vhd+}
0x1800000       0x200000        [-0x1802a00       charly-snap_1-copy.vhd-]        {+0xc01e00        charly-snap_1-conv.vhd+}
0x1a00000       0x200000        [-0x1a02c00       charly-snap_1-copy.vhd-]        {+0xe02000        charly-snap_1-conv.vhd+}
0x1c00000       0x200000        [-0x1c02e00       charly-snap_1-copy.vhd-]        {+0x1002200       charly-snap_1-conv.vhd+}
0x1e00000       0x200000        [-0x1e03000       charly-snap_1-copy.vhd-]        {+0x1202400       charly-snap_1-conv.vhd+}
0x2000000       0x200000        [-0x2003200       charly-snap_1-copy.vhd-]        {+0x1402600       charly-snap_1-conv.vhd+}
0x2200000       0x200000        [-0x2203400       charly-snap_1-copy.vhd-]        {+0x1602800       charly-snap_1-conv.vhd+}


user@laptop:~$ wdiff <(qemu-img info charly-snap_1-copy.vhd) <(qemu-img info charly-snap_1-conv.vhd)
image: [-charly-snap_1-copy.vhd-] {+charly-snap_1-conv.vhd+}
file format: vpc
virtual size: 1 GiB (1073995776 bytes)
disk size: [-24.1-] {+24+} MiB
cluster_size: 2097152
Child node '/file':
    filename: [-charly-snap_1-copy.vhd-] {+charly-snap_1-conv.vhd+}
    protocol type: file
    file length: [-36-] {+24+} MiB [-(37762560-] {+(25176576+} bytes)
    disk size: [-24.1-] {+24+} MiB
```


#### 5. Lecture des données

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 charly-snap_1-copy.vhd
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_A-read_1-copy bs=1M count=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_0-read_1-copy bs=1M count=12 skip=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_B-read_1-copy bs=1M count=12 skip=24 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0

user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 charly-snap_1-conv.vhd
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_A-read_1-conv bs=1M count=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_0-read_1-conv bs=1M count=12 skip=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_B-read_1-conv bs=1M count=12 skip=24 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp charly-mark_${mkid} charly-mark_${mkid}-read_1-copy && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_0 is OK

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp charly-mark_${mkid} charly-mark_${mkid}-read_1-conv && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_0 is OK

user@laptop:~/qsb $ qemu-img convert --output-format=vpc charly-snap_1-conv.vhd charly-snap_2-conv.vhd

user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 charly-snap_2-conv.vhd
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_A-read_2-conv bs=1M count=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_0-read_2-conv bs=1M count=12 skip=12 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=charly-mark_B-read_2-conv bs=1M count=12 skip=24 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp charly-mark_${mkid} charly-mark_${mkid}-read_2-conv && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_0 is OK
```
