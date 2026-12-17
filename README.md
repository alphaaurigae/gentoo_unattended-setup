# "Modular Gentoo Linux Setup
Automated/semi-automated chroot to simplify customization, scaling, cloning, and testing."
- ( Password prompts for cryptsetup, users and GPG setup)

## Status 17.12.2026

EXPRERIMENTAL TESTING - BUGFIX IN PROGRESS - USE ONLY EXPERIMENTAL , NO COMPLETED FULL SETUP WITH LATEST CHANGES.

done
```
var/pre_variables.sh
src/PRE/PARTITIONING.sh - solved bugs , general hardening
src/PRE/STAGE3.sh - verification update
src/PRE/IPTABLES.sh - basic iptables setup for chroot.
```

PRE pass - doc/log/PRE_635b0309a2bf54620ff8ac9934cdc516088b48d2
CHROOT not tested yet here .

DATED:

### Doc
doc/Readme.md

### Menu [15.06.2025]
> <p>PREPARE CHROOT STEP MENU</p>
![<p>booted...</p> ](img/screenshots/console_menu/Screenshot_2025-06-15_05-15-14.png)
> <p>RUN CHROOT STEP MENU</p>
![<p>booted...</p> ](img/screenshots/console_menu/Screenshot_2025-06-15_05-16-08.png)


### Sample [15.06.2025]
- asciinema MEMU guided setup example:
[![asciicast](https://asciinema.org/a/WBev3RCx6eeCV8hl1RjPp3JEr.svg)](https://asciinema.org/a/WBev3RCx6eeCV8hl1RjPp3JEr)
- asciinema NO MENU "semi automated" (needs prompts for optional: cryptsetup, GPG, kernel menuconfig
[![asciicast](https://asciinema.org/a/GPtccrnJy1a8vpCL7ULNqLlMm.svg)](https://asciinema.org/a/GPtccrnJy1a8vpCL7ULNqLlMm)



( Dated - this page is updated first): https://github.com/alphaaurigae/gentoo_unattended-setup/tree/master/doc
> <p>crypt boot</p>
![<p>booted...</p> ](img/screenshots/virtual_machine/virtualbox/Screenshot_2023-06-09_14-38-39.png)
> <p>booted gentoo VM lxdm - xfce</p>
![<p>booted...</p> ](img/screenshots/virtual_machine/virtualbox/Screenshot_2025-06-03_09-25-38.png)

