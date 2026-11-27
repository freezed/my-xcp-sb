# Tutoriel QCOW

Basé sur QEMU 10 (la version dans Debian 13) : `qemu-img` n'a **pas** de forme longue pour la plupart de ses flags.


## Fonctionnement

QCOW2 (QEMU Copy-On-Write 2) est le format natif de KVM/QEMU

- **En-tête au début du fichier** : magic, version, taille virtuelle, taille de cluster, offset des tables L1/L2.
- **Cluster** : unité d'allocation (64 KiB par défaut, jusqu'à 2M avec `cluster_size=`) ; l'allocation est à la demande (thin/sparse), seuls les clusters écrits existent et le fichier grossit à l'usage.
- Les clusters sont gérés par **compte de référence** (refcount table) : c'est ce que regarde `qemu-img check` ; la table L1/L2 endommagée est la corruption typique du format.
- Fonctionnalités du format : **snapshots internes**, **backing file** (chaîne COW, voir *Modifier*), compression/chiffrement optionnels.
- Taille virtuelle max : **~16 To** (clusters 64 KiB par défaut ; 2040 GiB pour le VHD).


### Manipulation basique

Avec [`qemu-nbd`](https://www.qemu.org/docs/master/tools/qemu-nbd.html) et Debian.

Utilisation des _snapshots natif_ : via une chaîne d'images ([_backing-files_](https://www.bitosis.nl/posts/qemu-backing-files/))

0. Preparation

```console
user@laptop:~$ sudo apt update && sudo apt install qemu-utils libvirt-daemon-system libvirt-clients
user@laptop:~$ sudo usermod -aG libvirt ${USER}
user@laptop:~$ ls --format=long /dev/kvm
user@laptop:~$ W_DIR="~/qsb"
user@laptop:~$ mkdir --parent ${W_DIR} && cd ${W_DIR}
```

1. Image initiale (`alpha-init_0`)

```sh
user@laptop:~/qsb $ sudo modprobe nbd
qemu-img create --format qcow2 alpha-init_0.qcow2 1G
Formatting 'alpha-init_0.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 lazy_refcounts=off refcount_bits=16

dd if=/dev/urandom of=mark-alpha_A bs=1M count=8 status=none
sudo qemu-nbd --connect /dev/nbd0 alpha-init_0.qcow2
sudo dd if=mark-alpha_A of=/dev/nbd0 bs=1M count=8 status=none
sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

qemu-img map alpha-init_0.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
```

2. Premier snapshot : `alpha-snap_1`

Une image QCOW2 peut être créée _au-dessus_ d'une autre image, dite **backing file** : c'est une couche incrémentale, les lectures retombent sur la couche de base et seules les écritures sont stockées dans la couche du dessus.

Dans les commandes ci-dessous, les lectures tomberont sur `alpha-init_0.qcow2`, les écritures restent dans `alpha-snap_1.qcow2`.

```sh
qemu-img create --format qcow2 --options backing_file=alpha-init_0.qcow2,backing_fmt=qcow2 alpha-snap_1.qcow2
Formatting 'alpha-snap_1.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 backing_file=alpha-init_0.qcow2 backing_fmt=qcow2 lazy_refcounts=off refcount_bits=16

dd if=/dev/urandom of=mark-alpha_B bs=1M count=8 status=none
sudo qemu-nbd --connect /dev/nbd0 alpha-snap_1.qcow2
sudo dd if=mark-alpha_B of=/dev/nbd0 bs=1M count=8 seek=64 status=none
sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

qemu-img info --backing-chain alpha-snap_1.qcow2
```

```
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
```

```shell
qemu-img map alpha-snap_1.qcow2
```

```
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
```

> `mark-alpha_A` et `mark-alpha_B`: 2 blocs de données de 8MiB (_Length `0x800000`_)
>
> _offset_ du _snapshot_: `seek=64 × bs=1M =  64 × 1 MiB = 64 MiB = 0x4000000` (`67108864`)


```shell
qemu-img compare alpha-init_0.qcow2 alpha-snap_1.qcow2
```

```
Content mismatch at offset 67108864!
```

> `67108864` = `0x4000000` = `64 MiB`


3. Vérification de l’intégrité (`mark-alpha_A` depuis `alpha-snap_1`)

```shell
sudo qemu-nbd --connect /dev/nbd0 alpha-snap_1.qcow2
sudo dd if=/dev/nbd0 of=mark-alpha_A-read bs=1M count=8 status=none
sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

cmp mark-alpha_A mark-alpha_A-read && echo "mark-alpha_A data is un-altered"
```

4. Second snapshot

```shell
qemu-img create --format qcow2 --options backing_file=alpha-snap_1.qcow2,backing_fmt=qcow2 alpha-snap_2.qcow2
Formatting 'alpha-snap_2.qcow2', fmt=qcow2 cluster_size=65536 extended_l2=off compression_type=zlib size=1073741824 backing_file=alpha-snap_1.qcow2 backing_fmt=qcow2 lazy_refcounts=off refcount_bits=16

dd if=/dev/urandom of=mark-alpha_C bs=1M count=8 status=none
sudo qemu-nbd --connect /dev/nbd0 alpha-snap_2.qcow2
sudo dd if=mark-alpha_C of=/dev/nbd0 bs=1M count=8 seek=128 status=none
sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected
```

```shell
qemu-img info --backing-chain alpha-snap_2.qcow2
```

```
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
```

```shell
qemu-img map alpha-snap_2.qcow2
```

```
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x50000         alpha-snap_1.qcow2
0x8000000       0x800000        0x50000         alpha-snap_2.qcow2
```

> `mark-alpha_A`, `mark-alpha_B` et `mark-alpha_C`: blocks de données de 8MiB (Length `0x800000`)
>
> _offset_ : `seek=64 × bs=1M =  64 × 1 MiB = 64 MiB = 0x4000000` (`67108864`)
> _offset_ : `seek=128 × bs=1M =  128 × 1 MiB = 128 MiB = 0x8000000` (`134217728`)

```shell
qemu-img compare alpha-init_0.qcow2 alpha-snap_2.qcow2
```

```
Content mismatch at offset 67108864!
```

```shell
qemu-img compare alpha-snap_1.qcow2 alpha-snap_2.qcow2
```

```
Content mismatch at offset 134217728!
```

5. Vérification de l’intégrité (`mark-alpha_B` depuis `alpha-snap_1`)

Juste pour prendre concience que pour récupérer correctement `mark-alpha_B`, `dd` a besoin d’un argument différent, pour aller lire après l’offset.

Si on conserve `seek=64`, la lecture incluera les données contenues dans l’offset, soit une marque de `64 + 8 = 72 MiB`.

Ici on utilise `skip=64` pour lire la seule marque.

```shell
sudo qemu-nbd --connect /dev/nbd0 alpha-snap_1.qcow2
sudo dd if=/dev/nbd0 of=mark-alpha_B-read bs=1M count=8 skip=64 status=none
sudo qemu-nbd --disconnect /dev/nbd0
/dev/nbd0 disconnected

cmp mark-alpha_B mark-alpha_B-read && echo "mark-alpha_B data is un-altered"
```

6. Fusionner `alpha-snap_1` dans `alpha-init_0`

```shell
qemu-img commit --base alpha-init_0.qcow2 alpha-snap_1.qcow2
Image committed.

qemu-img map alpha-snap_1.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x100000        0x950000        alpha-init_0.qcow2
0x4100000       0x100000        0x850000        alpha-init_0.qcow2
0x4200000       0x100000        0xa50000        alpha-init_0.qcow2
0x4300000       0x100000        0xc50000        alpha-init_0.qcow2
0x4400000       0x100000        0xe50000        alpha-init_0.qcow2
0x4500000       0x100000        0xb50000        alpha-init_0.qcow2
0x4600000       0x100000        0xf50000        alpha-init_0.qcow2
0x4700000       0x100000        0xd50000        alpha-init_0.qcow2

qemu-img map alpha-snap_2.qcow2
Offset          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x100000        0x950000        alpha-init_0.qcow2
0x4100000       0x100000        0x850000        alpha-init_0.qcow2
0x4200000       0x100000        0xa50000        alpha-init_0.qcow2
0x4300000       0x100000        0xc50000        alpha-init_0.qcow2
0x4400000       0x100000        0xe50000        alpha-init_0.qcow2
0x4500000       0x100000        0xb50000        alpha-init_0.qcow2
0x4600000       0x100000        0xf50000        alpha-init_0.qcow2
0x4700000       0x100000        0xd50000        alpha-init_0.qcow2
0x8000000       0x800000        0x50000         alpha-snap_2.qcow2
```

En fusionnant les données, [QEMU utilise `block-copy`](https://github.com/qemu/qemu/blob/master/block/block-copy.c) qui découpe la lecture/écriture en morceaux (alignés sur la taille de cluster, 64 KiB) qui sont envoyés en parallèle par plusieurs coroutines (8 coroutines par défaut).

Les écritures partent dans un ordre arbitraire, et le moteur de cluster de qcow2 alloue les clusters libres dans l'ordre d'arrivée des écritures, pas l'ordre des offsets.

Témoin de ce comportement : les valeurs de `Mapped to` : `0x950000`, `0x850000`, `0xa50000`, etc.

/!\ Attention, `commit` n’est pas déterministe, il est tout a fais possible que l’écriture se soit faite en moins, voir un seul bloc:

```console
user@laptop:~/qsb $ qemu-img map alpha-snap_2.qcow2
set          Length          Mapped to       File
0               0x800000        0x50000         alpha-init_0.qcow2
0x4000000       0x800000        0x850000        alpha-init_0.qcow2
0x8000000       0x800000        0x50000         alpha-snap_2.qcow2
```

/!\ Attention, `commit` sans l’option `--base` fusionnera les données sans conserver le lien entre `rebase` et `amend`. Dans ce cas la restoration de ce lien est possible avec `` ou `amend`, on ne traite pas ce cas ici.


_TODO: le contenu de `alpha-snap_1` était `mark-alpha_B` (8 MiB), avec 8 coroutines, ça donne `8 x 1MiB`. Si la donnée est d’un volume suppérieur a 8 MiB, est-ce que sa répartition restera en 8 parties, ou plus?_


7. Vérification de l’intégrité (`mark-alpha_B` depuis `alpha-snap_2.qcow2`)

```sh
sudo qemu-nbd --connect /dev/nbd0 alpha-snap_2.qcow2
sudo dd if=/dev/nbd0 of=mark-alpha_B-read-2 bs=1M count=8 skip=64 status=none
cmp mark-alpha_B mark-alpha_B-read-2 && echo "mark-alpha_B data is un-altered (again)"
sudo qemu-nbd --disconnect /dev/nbd0
```

Le _commit_ ne fait que copier le contenu de `alpha-snap_1` dans `alpha-init_0`.

Avant de supprimer `alpha-snap_1` qui est désormais inutile, on peut encore aller lire `mark-alpha_B` pour s’en assurer.

```sh
rm alpha-snap_1.qcow2
```

8. Convertir/normaliser `alpha-init_0`

_réécrit proprement l'image (normaliser) ; sert aussi à passer entre formats_

```shell
qemu-img convert --target-format qcow2 alpha-init_0.qcow2 alpha-init_0-converted.qcow2
qemu-img map alpha-init_0-converted.qcow2
```


## Définitions


### Cluster

Le **cluster** est l'unité d'allocation atomique de qcow2 : la plus petite tranche du disque que le format peut allouer, libérer ou pointer.

- **Taille** : 64 KiB par défaut (`0x10000`), configurable de 512 B à 2 MiB via `cluster_size=`.
- **Mécanisme** : le disque virtuel est découpé en clusters ; la table L2 (une entrée par cluster guest) traduit « offset guest → offset dans le fichier » (colonne `Mapped to` de `map`).
- **Dans ton `map`** : chaque `Length` est un multiple de `0x10000` ; `map` fusionne les clusters contigus.
- **Piège de granularité** : le guest écrit par secteurs de 512 B, mais l'allocation se fait par cluster de 64 KiB. Écrire 1 octet alloue le cluster entier : `foo.txt` (10 octets) consomme 64 KiB.
- **Régler la taille** : petit cluster = allocation fine, plus de métadonnées et de fragmentation ; grand cluster (ex. `2M` chez XCP-ng) = moins de métadonnées, meilleur débit en séquentiel, mais plus de gaspillage par écriture partielle.

**En une phrase** : brique de 64 KiB (par défaut) que qcow2 alloue et pointe via ses tables L1/L2 ; c'est l'unité derrière `Mapped to` et la raison de tes `Length` multiples de `0x10000`.


## Liens avec XCP-ng

Sur XCP-ng 8.3, un VDI est précisément un fichier `<VDI UUID>.qcow2` stocké dans le SR, et le SM le pilote via le même format qcow2.

La différence avec ton laptop :

- la couche de gestion est SM/XAPI (pas libvirt)
- le SR gère lui-même les noms
- la place et les snapshots en chaînes de backing files.