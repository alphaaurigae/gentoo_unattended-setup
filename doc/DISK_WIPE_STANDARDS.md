# Disk wipe standards

`DISK_WIPE_STANDARD` in `var/var_main.sh` selects the operation performed against `HDD1` before the installation partition table is created.

| Value | Intended target | Operation | Result |
| --- | --- | --- | --- |
| `VM` | VirtualBox and development disks | Remove signatures from existing partitions and the whole disk, zap GPT/MBR metadata, then zero the complete logical device for the configured pass count | Clean logical address space when at least one pass is enabled; not a guaranteed physical-media sanitization |
| `SSD` | SSDs and devices exposing block zeroout | Remove signatures and GPT/MBR metadata, then use `blkdiscard --zeroout` for the first pass when available and zero-write any remaining passes; fall back to zero writes for all passes | Clean logical address space when at least one pass is enabled; not a guaranteed physical-media sanitization |
| `HDD` | Rotating hard disks | Remove signatures and GPT/MBR metadata, then overwrite the complete logical device with zeros for the configured pass count | Full logical overwrite for the configured number of passes |

The default is `VM`. Select `SSD` or `HDD` explicitly for the corresponding physical device. The script does not infer a wipe standard from model, transport or rotational metadata.

Every profile is destructive. Before the operation, the script displays the resolved device path, model, size, serial, transport, rotational status, existing partitions and derived partition paths. It requires the exact confirmation string `WIPE <resolved-device> <profile>`.

The target is rejected if it is not a whole writable block disk, is used by a mounted filesystem or the live environment's boot parameters, backs active swap, or has active block-device holders. Active LVM, device-mapper, encryption or RAID mappings are not removed automatically. Deactivate only mappings whose backing devices have been verified to belong exclusively to the selected target, then rerun the preflight.

The `DISK_ZERO_OVERWRITE_COUNT` setting in `var/pre_variables.sh` controls full-device zeroing for all three profiles. It accepts an integer from `0` through `10` and defaults to `1`. A value of `0` disables the full-device overwrite but does not disable removal of existing partition signatures, whole-disk signatures or GPT/MBR metadata. Values from `1` through `10` perform that many logical zeroing passes. On SSD, `blkdiscard --zeroout` may perform the first pass; remaining passes use zero writes. If block-layer zeroout is unavailable or fails, all configured passes use zero writes.

With zero overwrite passes, recognizable filesystem and LVM signatures are still removed before partitioning, but old data outside those signatures remains in the logical address space and may be recoverable. One or more zeroing passes clear the accessible logical address space, but do not guarantee sanitization of remapped flash blocks or other inaccessible physical media.

The SSD profile does not require discard support or a particular device model. Any failed wipe, flush, signature verification, reread, partition creation or filesystem-formatting operation stops the PRE sequence.

The destructive confirmation requires an interactive terminal. Consequently, `./run.sh -a` also requires a terminal when the PRE partitioning step is reached.
