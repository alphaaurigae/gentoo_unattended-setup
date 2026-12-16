
SYSINITVAR="openrc" # openrc (Lowercase !important (for url fetch stage3 (!default); SYSTEMD (!todo)
STAGE3TAG="hardened-$SYSINITVAR"


## PARTITION SIZE
GRUB_SIZE="1MiB 1GiB"   # (!changeme) Bios grub sector start/end M for megabytes, G for gigabytes
BOOT_SIZE="1GiB 3GiB"   # (!changeme) Boot sector start/end
MAIN_SIZE="3GiB 100%" # (!changeme) Primary partition start/end

DISK_SKIP_WIPE_CONFIRMATION="NO"
DISK_SKIP_PARTITION_VERIFICATION="NO"

## PROFILE
STAGE3DEFAULT="latest-stage3-amd64-$STAGE3TAG" # Latest-stage3-amd64; latest-stage3-amd64-systemd; latest-stage3-amd64-nomultilib; latest-stage3-amd64-hardened; latest-stage3-amd64-hardened-selinux; latest-stage3-amd64-hardened-selinux+nomultilib; latest-stage3-amd64-hardened+nomultilib
CHROOTX="/mnt/gentoo"  # Chroot directory

# GPG_VERIFY
#
# STAGE3 SIGNATURE VERIFICATION src/PRE/STAGE3.sh 
#
# Stage 3 uses an explicitly pinned Gentoo release-signing identity.
# It does not trust arbitrary Gentoo-related signing keys.
#
# The Stage 3 verifier uses an isolated, temporary GNUPGHOME.
# The release key is retrieved through the configured HKPS keyserver.
# The keyserver is only a key-distribution mechanism; it is NOT the trust anchor.
#
# The actual trust anchor consists of these two pinned fingerprints:
#
#   Primary key:   13EBBDBEDE7A12775DFDB1BABB572E0E2D182910
#   Signing key:   534E4209AB49EEE1C19D96162C44695DB9F6043D
#
# The verifier explicitly checks:
#
#   1. The imported primary-key fingerprint matches the pinned primary fingerprint.
#   2. The expected signing subkey belongs to that primary key.
#   3. The primary key has certification capability.
#   4. The signing subkey has signing capability.
#   5. The primary key and signing subkey are not expired or revoked.
#   6. GPG reports exactly one VALIDSIG for each verified signature.
#   7. The VALIDSIG signing-subkey and primary-key fingerprints match the pinned values.
#   8. Invalid, expired and revoked signature/key status results are rejected.
#
# These checks apply to clear-signed release metadata, detached Stage 3 archive
# signatures, and the signed checksum metadata.
#
# EXPECTED GPG TRUST WARNINGS
#
# GPG may display:
#
#   Good signature ... [unknown]
#   WARNING: This key is not certified with a trusted signature!
#   There is no indication that the signature belongs to the owner.
#
# These warnings are expected with this implementation.
#
# The temporary GNUPGHOME intentionally has no ownertrust assignments or
# established Web-of-Trust certification chain. Consequently, GPG cannot
# establish a Web-of-Trust validity level for the key or its user IDs.
#
# This is separate from cryptographic signature verification.
# GPG's [unknown] validity label does NOT mean that the signature is invalid.
#
# Stage 3 does not use Web of Trust or ownertrust as its trust model.
# It establishes trust through explicit fingerprint pinning and independently
# validates the signing key and GPG's machine-readable VALIDSIG status.
#
# Do NOT assign ultimate ownertrust merely to suppress these warnings.
# Doing so would manufacture a Web-of-Trust relationship that Stage 3 does not use.
#
# FINGERPRINT PURPOSE
#
# Fingerprint                                  Purpose                                      Stage 3
# 13EBBDBEDE7A12775DFDB1BABB572E0E2D182910   Gentoo Automated Weekly Release primary key  Required
# DCD05B71EAB94199527F44ACDB6B8C1F96D8BF6D   Gentoo ebuild repository signing key         Not required
# 534E4209AB49EEE1C19D96162C44695DB9F6043D   Signing subkey belonging to fingerprint 1    Required
# D99EAC7379A850BCE47DA5F29E6438C817072058   Gentoo Linux Release Engineering key         Not required
#
# Only fingerprints 1 and 3 are used to authenticate Stage 3.
# Fingerprints 2 and 4 are retained for reference and other potential uses.
# They are NOT interchangeable Stage 3 signing identities.
#
# GPGV AS AN ALTERNATIVE
#
# gpgv is a dedicated OpenPGP signature-verification tool.
# It accepts an explicitly supplied keyring and considers every key in that
# keyring trusted. A keyring containing only the pinned Gentoo release key
# would therefore express the intended trust model directly.
#
# gpgv is NOT used in this implementation for the following reasons:
#
#   1. The current isolated GPG implementation already enforces explicit
#      primary-key and signing-subkey fingerprint pinning.
#   2. It already validates cryptographic signatures through GPG's status
#      interface and requires the exact expected VALIDSIG fingerprints.
#   3. It independently checks key expiration, revocation and capabilities.
#   4. gpgv assumes supplied keys are trustworthy and does not check whether
#      those keys are expired or revoked. Those checks would still have to be
#      implemented separately.
#   5. Replacing the current verification commands with gpgv would therefore
#      introduce another verification path without adding an independent
#      authenticity guarantee.
#
# COMPARISON
#
# Verification property                  Current GPG implementation    gpgv alternative
# --------------------------------------------------------------------------------------
# Isolated temporary key environment    Yes                           Yes
# Explicit primary fingerprint pinning  Yes                           Yes, separately enforced
# Exact signing-subkey fingerprint      Yes                           Yes, separately enforced
# Cryptographic signature verification Yes                           Yes
# Machine-readable signature status    Yes                           Yes
# Expiration checks                     Yes                           Must be implemented separately
# Revocation checks                     Yes                           Must be implemented separately
# Key capability checks                 Yes                           Must be implemented separately
# Web-of-Trust dependency                No                            No
# Additional implementation complexity No                            Yes
# Independent security improvement      Baseline                      No
#
# Decision:
# Retain the current GPG implementation. gpgv remains a technically valid
# alternative, but switching does not improve the security guarantees already
# enforced by the current implementation.
#
# Official gpgv documentation:
# https://gnupg.org/documentation/manuals/gnupg/gpgv.html
#
# Official Gentoo signing-key information:
# https://www.gentoo.org/downloads/signatures/

GPG_KEYSERV="hkps://keys.gentoo.org"                                     # https://sks-keyservers.net/overview-of-pools.php
GENTOO_EBUILD_KEYFINGERPRINT1="13EBBDBEDE7A12775DFDB1BABB572E0E2D182910" # Gentoo Linux Release Engineering (Automated Weekly Release Key) # https://www.gentoo.org/downloads/signatures/
GENTOO_EBUILD_KEYFINGERPRINT2="DCD05B71EAB94199527F44ACDB6B8C1F96D8BF6D" # Gentoo ebuild repository signing key (Automated Signing Key) # https://www.gentoo.org/downloads/signatures/
GENTOO_EBUILD_KEYFINGERPRINT3="534E4209AB49EEE1C19D96162C44695DB9F6043D" # 534E4209AB49EEE1C19D96162C44695DB9F6043D is a subkey of 13EBBDBEDE7A12775DFDB1BABB572E0E2D182910 https://forums.gentoo.org/viewtopic-t-1116176-start-0.html
GENTOO_EBUILD_KEYFINGERPRINT4="D99EAC7379A850BCE47DA5F29E6438C817072058" # Gentoo Linux Release Engineering (Gentoo Linux Release Signing Key) https://www.gentoo.org/downloads/signatures/
# Dl
GENTOO_RELEASE_URL="https://distfiles.gentoo.org/releases/amd64/autobuilds"

# NTP
NTP_SERVER_PRE="time-a-g.nist.gov"  # NTP server to be used during PRE chroot preparation, src/PRE/INIT.sh


# CHROOT FIREWALL

# PRE-CHROOT FIREWALL CONFIGURATION
# These settings configure the LiveCD firewall that remains active while the Gentoo
# target system is prepared in a chroot. They do not configure the installed system's
# firewall; that is handled separately by src/CHROOT/NETWORK/NETWORK_FIREWALL.sh.

# SSH INBOUND ACCESS

# Enable or disable new inbound SSH connections through this firewall.
# YES permits SSH only from the source CIDRs selected below; NO blocks new SSH connections.
PRE_IPTABLES_SSH_ENABLE="YES"

# TCP port on which the LiveCD SSH daemon listens.
# This changes firewall filtering only; it does not change sshd_config or restart sshd.
PRE_IPTABLES_SSH_PORT="22"

# Select which explicitly configured SSH source allowlists are active:
#
# LOCAL:
#   Use the trusted internal IPv4/IPv6 networks in LOCAL_IPV4_IN and LOCAL_IPV6_IN,
#   plus LOCAL_IPV4_EXTRA_IN and LOCAL_IPV6_EXTRA_IN.
#   Defaults include every RFC 1918 private IPv4 range and the IPv6 Unique Local
#   Address range. This covers the usual 10/8, 172.16/12, 192.168/16 and fc00::/7
#   networks used by home LANs, private enterprise/datacenter networks and private VPNs.
#
# REMOTE:
#   Use only REMOTE_IPV4_IN and REMOTE_IPV6_IN. Add stable public client addresses,
#   trusted remote-office egress CIDRs or trusted VPN egress CIDRs there.
#
# BOTH:
#   Combine LOCAL, LOCAL_EXTRA and REMOTE source lists for both address families.
#
# LOCAL and REMOTE are administrator-defined classifications; they do not detect
# physical location, private/public addressing, VPN use, NAT, datacenter ownership
# or government affiliation. A remote VPN subnet can be classified as LOCAL when trusted.
# Public datacenter, government or DoD ranges are not added automatically. Add only
# the actual routed CIDRs you have verified and explicitly trust.
# Behind NAT, use the source address the server sees after NAT or VPN routing.
# Use /32 for one IPv4 address and /128 for one IPv6 address.
# Source CIDRs with /0 are rejected to prevent accidentally opening SSH to every source.
# The exact current SSH client exception below is applied independently of this selection.
PRE_IPTABLES_SSH_ACCESS_MODE="LOCAL"

# Automatically permit the exact source address of the SSH session running this setup.
# YES adds /32 for IPv4 or /128 for IPv6 when SSH_CONNECTION or SSH_CLIENT is available.
# NO enforces only the CIDRs selected by SSH_ACCESS_MODE.
# This exception does not add a subnet or change the SSH daemon's authentication policy.
PRE_IPTABLES_SSH_AUTO_ALLOW_CURRENT_CLIENT="YES"

# Default trusted internal IPv4 ranges used by LOCAL and BOTH.
# 10.0.0.0/8 covers 10.0.0.0 through 10.255.255.255.
# 172.16.0.0/12 covers 172.16.0.0 through 172.31.255.255.
# 192.168.0.0/16 covers 192.168.0.0 through 192.168.255.255.
# These broad ranges maximize compatibility but trust every reachable source inside them.
# Narrow them to the actual trusted subnets when any part of these ranges is shared or untrusted.
PRE_IPTABLES_SSH_LOCAL_IPV4_IN="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16"

# Default trusted internal IPv6 range used by LOCAL and BOTH.
# fc00::/7 covers IPv6 Unique Local Addresses (ULA), including the commonly used fd00::/8.
# Globally routed IPv6 LAN or VPN prefixes must be added to LOCAL_IPV6_EXTRA_IN or REMOTE_IPV6_IN.
PRE_IPTABLES_SSH_LOCAL_IPV6_IN="fc00::/7"

# Additional trusted IPv4 CIDRs included by LOCAL and BOTH.
# Optional CGNAT/shared address space: 100.64.0.0/10. Add it only when your trusted
# network actually uses CGNAT and you trust every source that can reach the server through it.
# Also use this for specifically verified public datacenter, enterprise, government,
# DoD or VPN prefixes. Ownership alone is not proof that every host in an allocation is trusted.
PRE_IPTABLES_SSH_LOCAL_IPV4_EXTRA_IN=""

# Additional trusted IPv6 CIDRs included by LOCAL and BOTH.
# Use for explicitly trusted globally routed IPv6 LAN, enterprise, datacenter,
# government, DoD or VPN prefixes. Do not add a provider's entire allocation unless trusted.
PRE_IPTABLES_SSH_LOCAL_IPV6_EXTRA_IN=""

# Trusted external IPv4 CIDRs used by REMOTE and BOTH.
# Use an actual fixed public client address with /32 or a verified remote-office egress subnet.
# Do not copy documentation-only example addresses into a live configuration.
PRE_IPTABLES_SSH_REMOTE_IPV4_IN=""

# Trusted external IPv6 CIDRs used by REMOTE and BOTH.
# Use /128 for one address or the actual prefix assigned to a trusted remote network.
PRE_IPTABLES_SSH_REMOTE_IPV6_IN=""

# Maximum simultaneous tracked SSH connections per source IP before new SSH SYNs are dropped.
PRE_IPTABLES_SSH_MAX_CONN_PER_SOURCE="3"

# Maximum new SSH connection attempt rate per source IP. Supported units: /sec, /second,
# /min, /minute, /hour or /day. The configured burst permits a short initial burst.
PRE_IPTABLES_SSH_NEW_PER_SOURCE_RATE="4/min"

# Initial burst permitted before the SSH per-source rate limit applies.
PRE_IPTABLES_SSH_NEW_PER_SOURCE_BURST="3"

# SSH repeat-attempt tracking window in seconds.
PRE_IPTABLES_SSH_RECENT_SECONDS="600"

# Number of SSH attempts from one source within the recent window that triggers a drop
# on subsequent attempts. Modern kernels calculate xt_recent storage from this hitcount;
# older kernels may require ip_pkt_list_tot to be at least this value.
PRE_IPTABLES_SSH_RECENT_HITCOUNT="4"

# ADDITIONAL INBOUND SERVICES

# Additional inbound service ports in PORT/protocol format, separated by spaces,
# for example: "443/tcp 5353/udp". These accept NEW connections from any source address.
# New inbound TCP connections still pass through the general TCP protection chain.
# Keep empty unless a service must be reachable. Do not add the configured SSH port here.
PRE_IPTABLES_ALLOW_PORT_IN=""

# OUTBOUND SERVICE PORTS

# Outbound destination ports allowed to any remote address, as space-separated PORT/protocol entries.
# 80/tcp  = HTTP mirrors and downloads; keep for sources that still require plain HTTP.
# 443/tcp = HTTPS downloads, mirrors, Git-over-HTTPS, GPG HKPS keyservers and GPG WKD.
# 873/tcp = Gentoo Portage repository synchronization over rsync.
# Add 22/tcp only when outbound SSH is deliberately required, for example git+ssh or ssh:// sync.
# DNS (53), NTP (123) and legacy GPG HKP (11371) are controlled separately and must not be added here.
# DNS (UDP/TCP 53), NTP (UDP 123) and legacy GPG HKP (TCP 11371)
# are managed by dedicated firewall settings rather than PRE_IPTABLES_ALLOW_PORT_OUT.
#
# DNS:
#   PRE_IPTABLES_DNS_ALLOW_OUT
#   PRE_IPTABLES_DNS_ALLOW_ANY
#   PRE_IPTABLES_DNS_SERVERS_IPV4
#   PRE_IPTABLES_DNS_SERVERS_IPV6
#
#   Controls DNS access, including whether queries are restricted to explicitly
#   configured resolvers or permitted to any destination.
#
# NTP:
#   PRE_IPTABLES_NTP_ALLOW_OUT
#
#   Controls outbound time synchronization via UDP 123. Replies are permitted
#   through connection tracking.
#
# GPG HKP:
#   PRE_IPTABLES_GPG_HKP_ALLOW_OUT
#
#   Controls optional legacy, unencrypted GPG keyserver access via TCP 11371.
#   HKPS and WKD use HTTPS/TCP 443 and are already covered by the HTTPS rule.
#
# Do not add these ports to PRE_IPTABLES_ALLOW_PORT_OUT; their dedicated
# settings provide independent control over their destination and availability.

PRE_IPTABLES_ALLOW_PORT_OUT="80/tcp 443/tcp 873/tcp"

# Allow legacy GPG HKP keyservers on TCP/11371.
# YES permits unencrypted HKP traffic; use only for a specifically configured hkp:// keyserver.
# NO is recommended. HKPS and WKD normally use HTTPS/TCP 443, already allowed above.
# Local GPG signature verification does not require network access.
PRE_IPTABLES_GPG_HKP_ALLOW_OUT="NO"

# DNS OUTBOUND POLICY

# Enable or disable new outbound DNS requests. YES enables DNS; NO blocks new DNS requests.
PRE_IPTABLES_DNS_ALLOW_OUT="YES"

# DNS destination restriction:
# NO  = permit DNS only to DNS_SERVERS_IPV4 and DNS_SERVERS_IPV6.
# YES = permit UDP/TCP port 53 to any destination. NO is recommended.
PRE_IPTABLES_DNS_ALLOW_ANY="NO"

# Space-separated IPv4 DNS resolver addresses. Defaults are Cloudflare 1.1.1.1 for Families
# malware and phishing protection: 1.1.1.2 and 1.0.0.2. https://developers.cloudflare.com/1.1.1.1/ip-addresses/
# Replace only with trusted resolvers.
PRE_IPTABLES_DNS_SERVERS_IPV4="1.1.1.2 1.0.0.2"

# Space-separated IPv6 DNS resolver addresses corresponding to Cloudflare Families protection.
PRE_IPTABLES_DNS_SERVERS_IPV6="2606:4700:4700::1112 2606:4700:4700::1002"

# Update the system resolver configuration to use the DNS servers above.
# YES configures a regular resolv.conf atomically, NetworkManager through nmcli,
# systemd-resolved through resolvectl, or openresolv through resolvconf.
# NO leaves resolver configuration untouched. Use NO when another resolver manager owns it.
# Unsupported resolver-manager symlinks fail safely instead of being overwritten.
PRE_IPTABLES_DNS_CONFIGURE_RESOLV_CONF="YES"

# Resolver configuration path. Normally leave this as /etc/resolv.conf.
PRE_IPTABLES_DNS_RESOLV_CONF_PATH="/etc/resolv.conf"

# GENERAL INBOUND TCP PROTECTION

# Maximum simultaneous tracked inbound TCP connections per source IP before new SYNs are dropped.
# Applies after SSH source authorization and before accepting allowlisted SSH or any explicitly
# permitted inbound TCP service, on all interfaces. Closed ports and unallowlisted SSH sources
# are dropped before they can consume the permitted-service rate-limit buckets.
PRE_IPTABLES_TCP_MAX_CONN_PER_SOURCE="20"
