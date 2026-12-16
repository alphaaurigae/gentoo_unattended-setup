
# Howto - QUICKSTART - remote - STEPBYSTEP [This is a turbo quickstart - for detailed config options see full guides / var/* files}

> before you proceed, understand the repository as a whole.

## 1. Get your machine up and running with gentoo live CD

> Below you find a sample of how to start the ssh server and set a root pw on the gentoo-minimal live CD 

```
 $ /etc/init.d/sshd start
 $ passwd root
 $ if config
```
 - note the ip for step 2.


## 2. Sync the 'gentoo_unattended-setup' repository to the target 

see 'gentoo_unattended-setup/script/copy_files_rsync.sh'
This is a helper example to rsync the repo to the target.

the script assumes you exported '$WORKPATH_MAIN' in bashrc or your terminal session.
'export WORKPATH_MAIN="/home/$USER/Desktop"'
- see the script for details.
Update the target ip

```
✔ ~/Desktop/gentoo_unattended-setup [master ↑·2|✔] 
05:05 $ '/home/mmmm/Desktop/gentoo_unattended-setup/script/copy_files_rsync.sh' 
192.168.2.96
The authenticity of host '192.168.2.96 (192.168.2.96)' can't be established.
ED25519 key fingerprint is: SHA256:8Kn5T6VjPx8qKwceg/lYu2Bl4ND1pTRjKjiVq4wYRok
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added '192.168.2.96' (ED25519) to the list of known hosts.
(root@192.168.2.96) Password: 
sending incremental file list
gentoo_unattended-setup/
gentoo_unattended-setup/.gitignore
```


## 3. launch e.g

ssh to target and ./run.sh

```
05:05:51 [mmmm@mmmm-System-Product-Name:~/Desktop]$ ssh root@192.168.2.96
(root@192.168.2.96) Password: 
Welcome to the Gentoo Linux Minimal Installation CD!

The root password on this system has been auto-scrambled for security.

If any ethernet adapters were detected at boot, they should be auto-configured
if DHCP is available on your network.  Type "net-setup eth0" to specify eth0 IP
address settings by hand.

Check /etc/kernels/kernel-config-* for kernel configuration(s).
The latest version of the Handbook is always available from the Gentoo web
site by typing "links https://wiki.gentoo.org/wiki/Handbook".

To start an ssh server on this system, type "/etc/init.d/sshd start".  If you
need to log in remotely as root, type "passwd root" to reset root's password
to a known value.

Please report any bugs you find to https://bugs.gentoo.org. Be sure to include
detailed information about how to reproduce the bug you are reporting.

Thank you for using Gentoo Linux!
Last login: Wed Dec 16 04:05:36 UTC 2026 from 192.168.2.216 on ssh
p200300d1b73479fc9e58935adeb51603 ~ # cd gentoo_unattended-setup/
p200300d1b73479fc9e58935adeb51603 ~/gentoo_unattended-setup # ./run.sh -m
```

# 4. follow the menu for the steps of the pre and chroot setup. 

a) For a personalized set adjust the variables in gentoo_unattended-setup/var/*
b) Do not run the repository blindly on a bare metal setup - unless you understand the risks and implications of doing so.