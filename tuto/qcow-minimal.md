# Tutoriel QCOW

Basé sur QEMU 10 (la version dans Debian 13) et [`qemu-nbd`](https://www.qemu.org/docs/master/tools/qemu-nbd.html).


## Fonctionnement

QCOW2 (QEMU Copy-On-Write 2) est le format natif de KVM/QEMU

- **En-tête au début du fichier** : magic, version, taille virtuelle, taille de cluster, offset des tables L1/L2.
- **Cluster** : unité d'allocation (64 KiB par défaut, jusqu'à 2M avec `cluster_size=`) ; l'allocation est à la demande (thin/sparse), seuls les clusters écrits existent et le fichier grossit à l'usage.
- Les clusters sont gérés par **compte de référence** (refcount table) : c'est ce que regarde `qemu-img check` ; la table L1/L2 endommagée est la corruption typique du format.
- Fonctionnalités du format : **snapshots internes**, **backing file** (chaîne COW, voir *Modifier*), compression/chiffrement optionnels.
- Taille virtuelle max : **~16 To** (clusters 64 KiB par défaut ; 2040 GiB pour le VHD).


### Manipulation basique

Utilisation des _snapshots natif_ : via une chaîne d'images ([_backing-files_](https://www.bitosis.nl/posts/qemu-backing-files/))


#### 0. Preparation

```console
user@laptop:~$ sudo apt update && sudo apt install qemu-utils libvirt-daemon-system libvirt-clients
user@laptop:~$ sudo usermod --append --groups libvirt ${USER}
user@laptop:~$ ls --format=long /dev/kvm
user@laptop:~$ W_DIR="/home/${USER}/qsb"
user@laptop:~$ mkdir --parent ${W_DIR} && cd ${W_DIR}
user@laptop:~/qsb $ MARK_IDS=(A B C)
```

#### 1. Image initiale (`init_0`)

```console
user@laptop:~/qsb $ sudo modprobe nbd
user@laptop:~/qsb $ qemu-img create --format qcow2 alpha-init_0.qcow2 1G
Formatting 'alpha-init_0.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 lazy_refcounts=off refcount_bits=16

user@laptop:~/qsb $ dd if=/dev/urandom of=alpha-mark_A bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-init_0.qcow2
user@laptop:~/qsb $ sudo dd if=alpha-mark_A of=/dev/nbd0 bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ qemu-img map alpha-init_0.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
```


#### 2. Premier snapshot : `snap_1`

Une image QCOW2 peut être créée _au-dessus_ d'une autre image, dite _backing file_ : c'est une couche incrémentale, les lectures retombent sur la couche de base et seules les écritures sont stockées dans la couche du dessus.

Dans les commandes ci-dessous, les lectures tomberont sur `init_0`, les écritures restent dans `snap_1`.

```console
user@laptop:~/qsb $ qemu-img create --format qcow2 --options backing_file=alpha-init_0.qcow2,backing_fmt=qcow2 alpha-snap_1.qcow2
Formatting 'alpha-snap_1.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 backing_file=alpha-init_0.qcow2 backing_fmt=qcow2 lazy_refcounts=off refcount_bits=16

user@laptop:~/qsb $ dd if=/dev/urandom of=alpha-mark_B bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-snap_1.qcow2
user@laptop:~/qsb $ sudo dd if=alpha-mark_B of=/dev/nbd0 bs=1M count=8 seek=64 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ qemu-img info --backing-chain alpha-snap_1.qcow2
image: alpha-snap_1.qcow2
file format: qcow2
virtual size: 1 GiB (1073741824 bytes)
disk size: 8.03 MiB
cluster_size: 65536
backing file: alpha-init_0.qcow2
backing file format: qcow2
Format specific information:
    compat: 1.1
    compression type: zlib
    lazy refcounts: false
    refcount bits: 16
    corrupt: false
    extended l2: false
Child node '/file':
    filename: alpha-snap_1.qcow2
    protocol type: file
    file length: 8.31 MiB (8716288 bytes)
    disk size: 8.03 MiB

image: alpha-init_0.qcow2
file format: qcow2
virtual size: 1 GiB (1073741824 bytes)
disk size: 8.03 MiB
cluster_size: 65536
Format specific information:
    compat: 1.1
    compression type: zlib
    lazy refcounts: false
    refcount bits: 16
    corrupt: false
    extended l2: false
Child node '/file':
    filename: alpha-init_0.qcow2
    protocol type: file
    file length: 8.31 MiB (8716288 bytes)
    disk size: 8.03 MiB

user@laptop:~/qsb $ qemu-img map alpha-snap_1.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
```

> `mark_A` et `mark_B`: 2 blocs de données de 8MiB (_Length `0x800000`_)
>
> _offset_ du _snapshot_: `seek=64 × bs=1M =  64 × 1 MiB = 64 MiB = 0x4000000` (`67108864`)


```console
user@laptop:~/qsb $ qemu-img compare alpha-init_0.qcow2 alpha-snap_1.qcow2
Content mismatch at offset 67108864!
```

> `67108864` = `0x4000000` = `64 MiB`


#### 3. Lire `mark_A` depuis `snap_1`

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-snap_1.qcow2
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_A-read_1 bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ cmp alpha-mark_A alpha-mark_A-read_1 && echo "mark_A is OK"
alpha-mark_A is OK
```


#### 4. Second snapshot : `snap_2`

```console
user@laptop:~/qsb $ qemu-img create --format qcow2 --options backing_file=alpha-snap_1.qcow2,backing_fmt=qcow2 alpha-snap_2.qcow2
Formatting 'alpha-snap_2.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 backing_file=alpha-snap_1.qcow2 backing_fmt=qcow2 lazy_refcounts=off refcount_bits=16

user@laptop:~/qsb $ dd if=/dev/urandom of=alpha-mark_C bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-snap_2.qcow2
user@laptop:~/qsb $ sudo dd if=alpha-mark_C of=/dev/nbd0 bs=1M count=8 seek=128 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected
user@laptop:~/qsb $ qemu-img info --backing-chain alpha-snap_2.qcow2
image: alpha-snap_2.qcow2
file format: qcow2
virtual size: 1 GiB (1073741824 bytes)
disk size: 8.03 MiB
cluster_size: 65536
backing file: alpha-snap_1.qcow2
backing file format: qcow2
Format specific information:
    compat: 1.1
    compression type: zlib
    lazy refcounts: false
    refcount bits: 16
    corrupt: false
    extended l2: false
Child node '/file':
    filename: alpha-snap_2.qcow2
    protocol type: file
    file length: 8.31 MiB (8716288 bytes)
    disk size: 8.03 MiB

image: alpha-snap_1.qcow2
file format: qcow2
virtual size: 1 GiB (1073741824 bytes)
disk size: 8.03 MiB
cluster_size: 65536
backing file: alpha-init_0.qcow2
backing file format: qcow2
Format specific information:
    compat: 1.1
    compression type: zlib
    lazy refcounts: false
    refcount bits: 16
    corrupt: false
    extended l2: false
Child node '/file':
    filename: alpha-snap_1.qcow2
    protocol type: file
    file length: 8.31 MiB (8716288 bytes)
    disk size: 8.03 MiB

image: alpha-init_0.qcow2
file format: qcow2
virtual size: 1 GiB (1073741824 bytes)
disk size: 8.03 MiB
cluster_size: 65536
Format specific information:
    compat: 1.1
    compression type: zlib
    lazy refcounts: false
    refcount bits: 16
    corrupt: false
    extended l2: false
Child node '/file':
    filename: alpha-init_0.qcow2
    protocol type: file
    file length: 8.31 MiB (8716288 bytes)
    disk size: 8.03 MiB

user@laptop:~/qsb $ qemu-img map alpha-snap_2.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
0x8000000       0x800000        0x50000         alpha-snap_2.qcow2
```

> `mark_A`, `mark_B` et `mark_C`: blocs de données de 8MiB (Length `0x800000`)
>
> _offset_ : `seek=64 × bs=1M =  64 × 1 MiB = 64 MiB = 0x4000000` (`67108864`)
>
> _offset_ : `seek=128 × bs=1M =  128 × 1 MiB = 128 MiB = 0x8000000` (`134217728`)

```console
user@laptop:~/qsb $ qemu-img compare alpha-init_0.qcow2 alpha-snap_2.qcow2
Content mismatch at offset 67108864!

user@laptop:~/qsb $ qemu-img compare alpha-snap_1.qcow2 alpha-snap_2.qcow2
Content mismatch at offset 134217728!
```


#### 5. Lire `mark_A`, `mark_B` et `mark_C` depuis `snap_2`

Pour récupérer `mark_B` et `mark_C`, `dd` a besoin d’un argument différent, pour aller lire **après** l’offset.

Par exemple, pour `mark_B`, avec `seek=64` la lecture contient des `0` jusqu’à l’offset, soit un total de 72 MiB de données (`64 + 8 = 72 MiB`).

Ici `skip=<N>` permet de lire la marque seulement à partir de `<N>`.

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-snap_2.qcow2
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_A-read_2 bs=1M count=8 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_B-read_2 bs=1M count=8 skip=64 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_C-read_2 bs=1M count=8 skip=128 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp alpha-mark_${mkid} alpha-mark_${mkid}-read_2 && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_C is OK
```


#### 6. Chercher `mark_B` dans `init_0`

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-init_0.qcow2
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_B-read_0 bs=1M count=8 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ cmp alpha-mark_B alpha-mark_B-read_0 && echo "mark_B is OK"
alpha-mark_B alpha-mark_B-read_0 sont différents: octet 1, ligne 1
```

`mark_B` appartient a `snap_1`, la donnée n’existe pas dans `init_0`


#### 7. Fusion de `snap_2` dans `init_0`

```console
user@laptop:~/qsb $ qemu-img commit --base alpha-init_0.qcow2 alpha-snap_2.qcow2
Image committed.
```

En fusionnant les données, [QEMU utilise `block-copy`](https://github.com/qemu/qemu/blob/master/block/block-copy.c) qui découpe la lecture/écriture en morceaux (alignés sur la taille de cluster, 64 KiB) qui sont envoyés en parallèle par plusieurs coroutines (8 coroutines par défaut).

Les écritures partent dans un ordre arbitraire, et le moteur de cluster de qcow2 alloue les clusters libres dans l'ordre d'arrivée des écritures, pas l'ordre des offsets.

Témoin de ce comportement : les valeurs de `Mapped to` : `0x950000`, `0x850000`, `0xa50000`, etc.

```console
user@laptop:~/qsb $ qemu-img map alpha-init_0.qcow2 && qemu-img map alpha-snap_1.qcow2 && qemu-img map alpha-snap_2.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x700000        0x850000        alpha-init_0.qcow2
0x4700000       0x100000        0x1250000       alpha-init_0.qcow2
0x8000000       0x100000        0xf50000        alpha-init_0.qcow2
0x8100000       0x100000        0x1350000       alpha-init_0.qcow2
0x8200000       0x100000        0x1050000       alpha-init_0.qcow2
0x8300000       0x100000        0x1650000       alpha-init_0.qcow2
0x8400000       0x100000        0x1150000       alpha-init_0.qcow2
0x8500000       0x100000        0x1550000       alpha-init_0.qcow2
0x8600000       0x100000        0x1450000       alpha-init_0.qcow2
0x8700000       0x100000        0x1750000       alpha-init_0.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
0x8000000       0x100000        0xf50000        alpha-init_0.qcow2
0x8100000       0x100000        0x1350000       alpha-init_0.qcow2
0x8200000       0x100000        0x1050000       alpha-init_0.qcow2
0x8300000       0x100000        0x1650000       alpha-init_0.qcow2
0x8400000       0x100000        0x1150000       alpha-init_0.qcow2
0x8500000       0x100000        0x1550000       alpha-init_0.qcow2
0x8600000       0x100000        0x1450000       alpha-init_0.qcow2
0x8700000       0x100000        0x1750000       alpha-init_0.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
0x8000000       0x800000        0x50000         alpha-snap_2.qcow2

user@laptop:~/qsb $ ls -shw1 *w2
 25M alpha-init_0.qcow2
8,1M alpha-snap_1.qcow2
8,1M alpha-snap_2.qcow2

```

`commit` fusionne les données sans conserver le lien entre les images, si on fusionne seulement une partie des images de la chaîne, il faut s’assurer de recréer la cohérence de la chaine avant de supprimer les images dont le contenu à été fusionné dans une aautre (voir du côté de  `rebase` et `amend`)

`commit` n’est pas déterministe. L’ordre et la taille des blocs n’est pas garantie.


#### 8. Lire `mark_A`, `mark_B` et `mark_C` depuis `init_0`

Avant de supprimer `snap_1` et `snap_2`, désormais inutile, on peut encore aller lire les 3 marqueurs dans `init_0` pour s’assurer de leur présence.

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-init_0.qcow2
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_A-read_0c bs=1M count=8 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_B-read_0c bs=1M count=8 skip=64 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_C-read_0c bs=1M count=8 skip=128 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp alpha-mark_${mkid} alpha-mark_${mkid}-read_0c && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_C is OK

rm *snap_* *read_*
```


#### 9. Convertir/normaliser `init_0`

Maintenant qu’il n’y a plus d’image liées, ont peut _normaliser_ `init_0` :

```console
user@laptop:~/qsb $ qemu-img map alpha-init_0.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x700000        0x850000        alpha-init_0.qcow2
0x4700000       0x100000        0x1250000       alpha-init_0.qcow2
0x8000000       0x100000        0xf50000        alpha-init_0.qcow2
0x8100000       0x100000        0x1350000       alpha-init_0.qcow2
0x8200000       0x100000        0x1050000       alpha-init_0.qcow2
0x8300000       0x100000        0x1650000       alpha-init_0.qcow2
0x8400000       0x100000        0x1150000       alpha-init_0.qcow2
0x8500000       0x100000        0x1550000       alpha-init_0.qcow2
0x8600000       0x100000        0x1450000       alpha-init_0.qcow2
0x8700000       0x100000        0x1750000       alpha-init_0.qcow2

user@laptop:~/qsb $ qemu-img convert --target-format qcow2 alpha-init_0.qcow2 alpha-init_0-converted.qcow2
user@laptop:~/qsb $ qemu-img map alpha-init_0-converted.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0-converted.qcow2
0x4000000       0x800000        0x850000        alpha-init_0-converted.qcow2
0x8000000       0x800000        0x1050000       alpha-init_0-converted.qcow2
```
Et nos données sont toujours présentes :

```console
user@laptop:~/qsb $ sudo qemu-nbd --connect /dev/nbd0 alpha-init_0-converted.qcow2
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_A-read_0 bs=1M count=8 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_B-read_0 bs=1M count=8 skip=64 status=none
user@laptop:~/qsb $ sudo dd if=/dev/nbd0 of=alpha-mark_C-read_0 bs=1M count=8 skip=128 status=none
user@laptop:~/qsb $ sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

user@laptop:~/qsb $ for mkid in ${MARK_IDS[@]} ; do cmp alpha-mark_${mkid} alpha-mark_${mkid}-read_0 && echo "mark_${mkid} is OK"; done
mark_A is OK
mark_B is OK
mark_C is OK
```

Voilà 🎉
