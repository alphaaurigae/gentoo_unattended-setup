# Disk wipe standards

`DISK_WIPE_STANDARD` in `var/var_main.sh` selects the operation performed against `HDD1` before the installation partition table is created.

| Value | Intended target | Operation | Result |
| --- | --- | --- | --- |
| `VM` | VirtualBox and development disks | Remove signatures from existing partitions and the whole disk, zap GPT/MBR metadata, then zero the first and last 16 MiB | Clean installation metadata without overwriting the full virtual disk |
| `SSD` | SSDs and devices exposing discard | Remove signatures and GPT/MBR metadata, then discard the whole logical device | Clean logical storage; not a guaranteed secure erase |
| `HDD` | Rotating hard disks | Remove signatures and GPT/MBR metadata, then overwrite the complete logical device once with zeros | Full single-pass overwrite |

The default is `VM`. Select `SSD` or `HDD` explicitly for the corresponding physical device. The script does not infer a wipe standard from model, transport or rotational metadata.

Every profile is destructive. Before the operation, the script displays the resolved device path, model, size, serial, transport, rotational status, existing partitions and derived partition paths. It requires the exact confirmation string `WIPE <resolved-device> <profile>`.

The target is rejected if it is not a whole writable block disk, is used by a mounted filesystem or the live environment's boot parameters, backs active swap, or has active block-device holders. Active LVM, device-mapper, encryption or RAID mappings are not removed automatically. Deactivate only mappings whose backing devices have been verified to belong exclusively to the selected target, then rerun the preflight.

`VM` removes partition and filesystem metadata and zeros the disk edges; it does not erase the complete contents of the virtual disk. `SSD` uses whole-device discard and does not invoke ATA Secure Erase, NVMe Sanitize or equivalent firmware sanitization. `HDD` performs one complete zero-write pass and is not a substitute for an audited sanitization process for sensitive data.

`SSD` requires the target to advertise discard support. There is no automatic fallback to another wipe profile if discard is unavailable or fails. Any failed wipe, reread, partition creation or filesystem-formatting operation stops the PRE sequence.

The destructive confirmation requires an interactive terminal. Consequently, `./run.sh -a` also requires a terminal when the PRE partitioning step is reached.
