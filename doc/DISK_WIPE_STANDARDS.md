# Disk wipe standards

`DISK_WIPE_STANDARD` in `var/var_main.sh` selects the operation performed against `HDD1` before the installation partition table is created.

| Value | Intended target | Operation | Result |
| --- | --- | --- | --- |
| `VM` | VirtualBox and development disks | Remove signatures from existing partitions and the whole disk, zap GPT/MBR metadata, then zero the complete logical device | Clean logical address space; not a guaranteed physical-media sanitization |
| `SSD` | SSDs and devices exposing block zeroout | Remove signatures and GPT/MBR metadata, then zero-fill the complete logical device with `blkdiscard --zeroout`, falling back to writes | Clean logical address space; not a guaranteed physical-media sanitization |
| `HDD` | Rotating hard disks | Remove signatures and GPT/MBR metadata, then overwrite the complete logical device once with zeros | Full single-pass logical overwrite |

The default is `VM`. Select `SSD` or `HDD` explicitly for the corresponding physical device. The script does not infer a wipe standard from model, transport or rotational metadata.

Every profile is destructive. Before the operation, the script displays the resolved device path, model, size, serial, transport, rotational status, existing partitions and derived partition paths. It requires the exact confirmation string `WIPE <resolved-device> <profile>`.

The target is rejected if it is not a whole writable block disk, is used by a mounted filesystem or the live environment's boot parameters, backs active swap, or has active block-device holders. Active LVM, device-mapper, encryption or RAID mappings are not removed automatically. Deactivate only mappings whose backing devices have been verified to belong exclusively to the selected target, then rerun the preflight.

All three profiles clear the complete logical address space before creating partitions. `VM` and `HDD` perform a complete zero-write pass. `SSD` attempts block-layer zeroout with `blkdiscard --zeroout` and falls back to a complete zero-write pass if unavailable or unsuccessful. These operations remove old filesystem and LVM metadata from the accessible logical address space, but do not guarantee sanitization of remapped flash blocks or other inaccessible physical media.

The SSD profile does not require discard support or a particular device model. It uses `blkdiscard --zeroout` where available and otherwise falls back to zero-writing every logical block. Any failed wipe, flush, signature verification, reread, partition creation or filesystem-formatting operation stops the PRE sequence.

The destructive confirmation requires an interactive terminal. Consequently, `./run.sh -a` also requires a terminal when the PRE partitioning step is reached.
