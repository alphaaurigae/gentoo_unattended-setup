#!/bin/bash

# Helper script to sync gentoo_unattended-setup to the chroot target livecd ssh
# Target IP is the IP of the gentoo minimal live CD machine, on which you started the SSH server e.g prequisite:
#
# $ /etc/init.d/sshd start
# $ passwd root
# $ if config
# 
# Now sync the repository to the "target" eg.
# $ '/home/mmmm/Desktop/gentoo_unattended-setup/script/copy_files_rsync.sh' 
# 192.168.2.96
# The authenticity of host '192.168.2.96 (192.168.2.96)' can't be established.
# ED25519 key fingerprint is: SHA256:hVaWsoTskXbIHNYUuz1epY3BOCKzbhjH0Cey5hIhaRw
# This key is not known by any other names.
# Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
# Warning: Permanently added '192.168.2.96' (ED25519) to the list of known hosts.
# (root@192.168.2.96) Password: 
# sending incremental file list
# gentoo_unattended-setup/
# ...
#

#
# assumed your .bashrc contains:
# Set desktop as default workdir for seamless work integration.
# export WORKPATH_MAIN="/home/$USER/Desktop"
#

##################################################################################

# Repo DIR to sync to target.
GITREPODIR="$WORKPATH_MAIN/gentoo_unattended-setup"

# Set the target IP(s) to sync $GITREPODIR to - the ip you obtained in the prequisit goes here.
VMIPV4_LIST=(
	192.168.2.96
)

##################################################################################

# Terminal colors ...
BOLD=$(tput bold)
RESET=$(tput sgr0)
BLACK=$(tput setaf 0)
RED=$(tput setaf 1)
GREEN=$(tput setaf 2)
YELLOW=$(tput setaf 3)
BLUE=$(tput setaf 4)
MAGENTA=$(tput setaf 5)
CYAN=$(tput setaf 6)
WHITE=$(tput setaf 7)

BRIGHT_BLACK=$(tput setaf 8)
BRIGHT_RED=$(tput setaf 9)
BRIGHT_GREEN=$(tput setaf 10)
BRIGHT_YELLOW=$(tput setaf 11)
BRIGHT_BLUE=$(tput setaf 12)
BRIGHT_MAGENTA=$(tput setaf 13)
BRIGHT_CYAN=$(tput setaf 14)
BRIGHT_WHITE=$(tput setaf 15)


RSYNC_REPO_TO_VBOX() {
	local ip="$1"
	local remote="root@$ip"

	printf "%s%s%s\n" "${BOLD}${GREEN}" "$ip" "${RESET}"

	rsync -av --recursive \
		"$GITREPODIR" \
		"$remote:/root/" || {
			printf "%srsync to %s failed.%s\n" \
				"${BOLD}${YELLOW}" "$ip" "${RESET}"
			return 1
		}

	return 0
}

for ip in "${VMIPV4_LIST[@]}"; do
	if [[ ! "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
		printf "%sInvalid IPv4 address: %s%s\n" \
			"${BOLD}${RED}" "$ip" "${RESET}"
		continue
	fi

	IFS='.' read -r -a octets <<< "$ip"

	valid=true

	for octet in "${octets[@]}"; do
		if ((10#$octet > 255)); then
			valid=false
			break
		fi
	done

	if [[ "$valid" != true ]]; then
		printf "%sInvalid IPv4 address: %s%s\n" \
			"${BOLD}${RED}" "$ip" "${RESET}"
		continue
	fi

	RSYNC_REPO_TO_VBOX "$ip"
done