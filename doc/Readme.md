# Usage

## Note:
> If run on virtualbox KVM ```march="native"``` does not work - at least with ```VIDEODRIVER="virtualbox"``` on ```etc/portage/make.conf```. CPU specific ```march=``` (PRESET_MARCH=) setting for ```etc/portage/make.conf``` (```var/var_main.sh``` variables) e.g ```march="znver1"``` required.

> Script with default setting both ```LVM root``` and ```LVM on cryptsetup root``` work to boot as well as build chroot without error for the complete set of the script.

> Default ```cryptsetup``` without ```argon2``` on ```bios``` due to lack of ```grub2``` support for ```argon2```. 

> All functions print a start and end notice as defined through the ```NOTICE_START``` and ```NOTICE_END``` functions in func/func_main.sh. E.g  ```SWAPFILE ... START ... ``` as debug helper on the terminal output to locate errors and warnings.


## Testing

> Step functions for the chroot preparation and chroot parts are designed to be able to run multiple times to correct mistakes / changes (
- It seems to work fine, but for a clean workflow it may be advantagous to use a clean safe state on the VM for VM setup & testing.)


### Sample VM
1. Config variables - default settings should do for a testrun (except for march= variable depending on CPU arch to be set in var/var_main.sh
2. Deploy virtualbox gentoo minimal ISO with sample setup of doc/VM_default_set.md


### Sample workflow for VM testing / dev.

1. Adjust variables in var/* , for a sample run only necessary to change "PRESET_MARCH=" in var/var_main.sh
2. Start ssh on guest VM, passwd root && ifconfig (get vm ip).
3. Open a terminal for the rsync script --> Adjust rsync ip script/copy_files_rsync.sh --> ./copy_files_rsync.sh
4. ssh root@192.168.178.99 && VM && cd gentoo_unattended-setup && ./run.sh -m
5. Run steps (Or with the new VM --> Save the VM state --> Clone the VM --> Start the cloned VM to run the next step(s).
6. Save the VM after the next step is completed --> Delete the old state VM --> Clone the VM with the completed step
.... repeat 1-6 as needed.



### Variables for chroot setup var/*:

```
https://github.com/alphaaurigae/gentoo_unattended-setup/var
```

- Variables for "modular" easy change of functionality.


### Functions 
```
https://github.com/alphaaurigae/gentoo_unattended-setup/func/
```
- func/* shared functions for scriptwide shared use. E.g menu funcitonality, functions for emerge, terminal colors etc.

- src/* scripts for the chroot preparation and chroot steps.

### Configs in configs/* 
-  Mostly predefined config files, mostly as template placeholders for src/* functions to work with a predictive environment e.g file editing.


