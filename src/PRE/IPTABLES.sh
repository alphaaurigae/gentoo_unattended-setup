# PRE-CHROOT FIREWALL FOR THE LIVECD ENVIRONMENT.
# Configuration is defined in var/pre_variables.sh; the installed system firewall
# is configured separately by src/CHROOT/NETWORK/NETWORK_FIREWALL.sh.

IPTABLES_VALIDATE_UINT() {
	local VALUE="$1"
	local MINIMUM="$2"
	local MAXIMUM="$3"
	[[ "$VALUE" =~ ^[0-9]{1,9}$ ]] || return 1
	(( 10#$VALUE >= MINIMUM && 10#$VALUE <= MAXIMUM ))
}

IPTABLES_VALIDATE_RATE() {
	[[ "$1" =~ ^[1-9][0-9]{0,5}/(sec|second|min|minute|hour|day)$ ]]
}

IPTABLES_VALIDATE_IPV4_ADDRESS() {
	local ADDRESS="$1"
	local OCTET
	local -a OCTETS=()
	[[ "$ADDRESS" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
	IFS=. read -r -a OCTETS <<< "$ADDRESS"
	(( ${#OCTETS[@]} == 4 )) || return 1
	for OCTET in "${OCTETS[@]}"; do
		[[ "$OCTET" =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1
		(( 10#$OCTET <= 255 )) || return 1
	done
}

IPTABLES_VALIDATE_IPV4_CIDR() {
	local VALUE="$1"
	local ADDRESS="${VALUE%%/*}"
	local PREFIX=32
	[[ "$VALUE" != */*/* ]] || return 1
	[[ "$VALUE" == */* ]] && PREFIX="${VALUE#*/}"
	IPTABLES_VALIDATE_UINT "$PREFIX" 1 32 || return 1
	IPTABLES_VALIDATE_IPV4_ADDRESS "$ADDRESS"
}

IPTABLES_VALIDATE_IPV6_ADDRESS() {
	local ADDRESS="$1"
	local IPV4_PART
	local IPV4_PREFIX
	local IPV4_HEX1
	local IPV4_HEX2
	local LEFT
	local RIGHT
	local GROUP
	local -a IPV4_OCTETS=()
	local -a LEFT_GROUPS=()
	local -a RIGHT_GROUPS=()
	local -a IPV6_GROUPS=()
	[[ "$ADDRESS" == *:* && "$ADDRESS" =~ ^[0-9A-Fa-f:.]+$ && "$ADDRESS" != *:::* ]] || return 1
	if [[ "$ADDRESS" == *.* ]]; then
		IPV4_PART="${ADDRESS##*:}"
		IPTABLES_VALIDATE_IPV4_ADDRESS "$IPV4_PART" || return 1
		IFS=. read -r -a IPV4_OCTETS <<< "$IPV4_PART"
		IPV4_HEX1=$(printf '%x' "$((10#${IPV4_OCTETS[0]} * 256 + 10#${IPV4_OCTETS[1]}))")
		IPV4_HEX2=$(printf '%x' "$((10#${IPV4_OCTETS[2]} * 256 + 10#${IPV4_OCTETS[3]}))")
		IPV4_PREFIX="${ADDRESS%:*}"
		ADDRESS="${IPV4_PREFIX}:${IPV4_HEX1}:${IPV4_HEX2}"
	fi
	if [[ "$ADDRESS" == *::* ]]; then
		LEFT="${ADDRESS%%::*}"
		RIGHT="${ADDRESS#*::}"
		[[ "$RIGHT" != *::* ]] || return 1
		[[ -z "$LEFT" || ( "$LEFT" != :* && "$LEFT" != *: ) ]] || return 1
		[[ -z "$RIGHT" || ( "$RIGHT" != :* && "$RIGHT" != *: ) ]] || return 1
		[[ -z "$LEFT" ]] || IFS=: read -r -a LEFT_GROUPS <<< "$LEFT"
		[[ -z "$RIGHT" ]] || IFS=: read -r -a RIGHT_GROUPS <<< "$RIGHT"
		(( ${#LEFT_GROUPS[@]} + ${#RIGHT_GROUPS[@]} < 8 )) || return 1
		IPV6_GROUPS=("${LEFT_GROUPS[@]}" "${RIGHT_GROUPS[@]}")
	else
		[[ "$ADDRESS" != :* && "$ADDRESS" != *: ]] || return 1
		IFS=: read -r -a IPV6_GROUPS <<< "$ADDRESS"
		(( ${#IPV6_GROUPS[@]} == 8 )) || return 1
	fi
	for GROUP in "${IPV6_GROUPS[@]}"; do
		[[ "$GROUP" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
	done
}

IPTABLES_VALIDATE_IPV6_CIDR() {
	local VALUE="$1"
	local ADDRESS="${VALUE%%/*}"
	local PREFIX=128
	[[ "$VALUE" != */*/* ]] || return 1
	[[ "$VALUE" == */* ]] && PREFIX="${VALUE#*/}"
	IPTABLES_VALIDATE_UINT "$PREFIX" 1 128 || return 1
	IPTABLES_VALIDATE_IPV6_ADDRESS "$ADDRESS"
}

IPTABLES_PARSE_PORT_RULE() {
	local VALUE="$1"
	local PORT
	local PROTOCOL
	[[ "$VALUE" =~ ^([0-9]{1,5})/(tcp|udp)$ ]] || {
		printf 'FATAL: Invalid port rule: %s. Expected PORT/tcp or PORT/udp.\n' "$VALUE" >&2
		return 1
	}
	PORT=$((10#${BASH_REMATCH[1]}))
	PROTOCOL="${BASH_REMATCH[2]}"
	(( PORT >= 1 && PORT <= 65535 )) || {
		printf 'FATAL: Invalid port number in rule: %s\n' "$VALUE" >&2
		return 1
	}
	printf '%s %s\n' "$PORT" "$PROTOCOL"
}

IPTABLES_DETECT_NICS() {
	local DEV
	local NIC
	local INDEX=1
	local OLD_NUM_NICS="${NUM_NICS:-0}"
	[[ "$OLD_NUM_NICS" =~ ^[0-9]+$ ]] || OLD_NUM_NICS=0
	for (( INDEX = 1; INDEX <= OLD_NUM_NICS; INDEX += 1 )); do
		unset "NIC${INDEX}"
	done
	INDEX=1
	for DEV in /sys/class/net/*; do
		[[ -d "$DEV" ]] || continue
		NIC="${DEV##*/}"
		[[ "$NIC" == lo ]] && continue
		printf -v "NIC${INDEX}" '%s' "$NIC"
		export "NIC${INDEX}"
		(( INDEX += 1 ))
	done
	NUM_NICS=$((INDEX - 1))
	export NUM_NICS
}

IPTABLES_APPEND_PORT_RULES() {
	local RULES_FILE="$1"
	local CHAIN="$2"
	local RULE
	local PARSED
	local PORT
	local PROTOCOL
	shift 2
	for RULE in "$@"; do
		PARSED="$(IPTABLES_PARSE_PORT_RULE "$RULE")" || return 1
		read -r PORT PROTOCOL <<< "$PARSED"
		case "${CHAIN}:${PROTOCOL}" in
			INPUT:tcp)
				printf '%s\n' "-A INPUT -p tcp --syn --dport ${PORT} -m conntrack --ctstate NEW -j TCP_GUARD" "-A INPUT -p tcp --syn --dport ${PORT} -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
				;;
			*:tcp)
				printf '%s\n' "-A ${CHAIN} -p tcp --syn --dport ${PORT} -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
				;;
			*:udp)
				printf '%s\n' "-A ${CHAIN} -p udp --dport ${PORT} -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
				;;
		esac
	done
}

IPTABLES_APPEND_TCP_GUARD() {
	local RULES_FILE="$1"
	local FAMILY="$2"
	local CONNLIMIT="$3"
	local SOURCE_RATE="$4"
	local SOURCE_BURST="$5"
	local SUBNET_RATE="$6"
	local SUBNET_BURST="$7"
	local SUBNET_MASK="$8"
	local SYN_SECONDS="$9"
	local SYN_HITCOUNT="${10}"
	local LOG_VALUE="${11}"
	local GLOBAL_RATE="${12}"
	local GLOBAL_BURST="${13}"
	local CONNLIMIT_MASK=32
	local RATE_NAME="pre_tcp4"
	(( FAMILY == 6 )) && {
		CONNLIMIT_MASK=128
		RATE_NAME="pre_tcp6"
	}
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m connlimit --connlimit-above ${CONNLIMIT} --connlimit-mask ${CONNLIMIT_MASK} -j TCP_GUARD_DROP" >> "$RULES_FILE"
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m recent --rcheck --seconds ${SYN_SECONDS} --hitcount ${SYN_HITCOUNT} --name pre_syn${FAMILY} --rsource -j TCP_GUARD_DROP" >> "$RULES_FILE"
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m recent --set --name pre_syn${FAMILY} --rsource" >> "$RULES_FILE"
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m hashlimit --hashlimit-name ${RATE_NAME}_src --hashlimit-mode srcip --hashlimit-above ${SOURCE_RATE} --hashlimit-burst ${SOURCE_BURST} --hashlimit-htable-expire 600000 -j TCP_GUARD_DROP" >> "$RULES_FILE"
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m hashlimit --hashlimit-name ${RATE_NAME}_net --hashlimit-mode srcip --hashlimit-srcmask ${SUBNET_MASK} --hashlimit-above ${SUBNET_RATE} --hashlimit-burst ${SUBNET_BURST} --hashlimit-htable-expire 600000 -j TCP_GUARD_DROP" >> "$RULES_FILE"
	printf '%s\n' "-A TCP_GUARD -p tcp --syn -m limit --limit ${GLOBAL_RATE} --limit-burst ${GLOBAL_BURST} -j RETURN" >> "$RULES_FILE"
	printf '%s\n' '-A TCP_GUARD -p tcp --syn -j TCP_GUARD_DROP' >> "$RULES_FILE"
	[[ "$LOG_VALUE" == YES ]] && printf '%s\n' '-A TCP_GUARD_DROP -m limit --limit 5/min --limit-burst 10 -j LOG --log-prefix "PRE_TCP_GUARD_DROP: " --log-level 4' >> "$RULES_FILE"
	printf '%s\n' '-A TCP_GUARD_DROP -j DROP' >> "$RULES_FILE"
}

IPTABLES_APPEND_SSH_RULES() {
	local RULES_FILE="$1"
	local PORT="$2"
	local FAMILY="$3"
	local CONNLIMIT="$4"
	local RATE="$5"
	local BURST="$6"
	local RECENT_SECONDS="$7"
	local RECENT_HITCOUNT="$8"
	local LOG_VALUE="$9"
	local SOURCE
	local MASK=32
	local RATE_NAME="pre_ssh4"
	(( FAMILY == 6 )) && {
		MASK=128
		RATE_NAME="pre_ssh6"
	}
	printf '%s\n' "-A INPUT -p tcp --dport ${PORT} -m conntrack --ctstate NEW -j SSH_IN" >> "$RULES_FILE"
	for SOURCE in "${@:10}"; do
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -m connlimit --connlimit-above ${CONNLIMIT} --connlimit-mask ${MASK} -j SSH_DROP" >> "$RULES_FILE"
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -m hashlimit --hashlimit-name ${RATE_NAME}_rate --hashlimit-mode srcip --hashlimit-above ${RATE} --hashlimit-burst ${BURST} --hashlimit-htable-expire 600000 -j SSH_DROP" >> "$RULES_FILE"
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -m recent --rcheck --seconds ${RECENT_SECONDS} --hitcount ${RECENT_HITCOUNT} --rttl --name ${RATE_NAME}_recent --rsource -j SSH_DROP" >> "$RULES_FILE"
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -m recent --set --name ${RATE_NAME}_recent --rsource" >> "$RULES_FILE"
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -j TCP_GUARD" "-A SSH_IN -s ${SOURCE} -p tcp --syn -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
		printf '%s\n' "-A SSH_IN -s ${SOURCE} -p tcp --dport ${PORT} ! --syn -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
	done
	printf '%s\n' '-A SSH_IN -j SSH_DROP' >> "$RULES_FILE"
	[[ "$LOG_VALUE" == YES ]] && printf '%s\n' '-A SSH_DROP -m limit --limit 5/min --limit-burst 10 -j LOG --log-prefix "PRE_SSH_DROP: " --log-level 4' >> "$RULES_FILE"
	printf '%s\n' '-A SSH_DROP -j DROP' >> "$RULES_FILE"
}

IPTABLES_APPEND_DNS_RULES() {
	local RULES_FILE="$1"
	local SERVER
	shift
	for SERVER in "$@"; do
		printf '%s\n' "-A OUTPUT -p udp -d ${SERVER} --dport 53 -m conntrack --ctstate NEW -j ACCEPT" "-A OUTPUT -p tcp -d ${SERVER} --dport 53 -m conntrack --ctstate NEW -j ACCEPT" >> "$RULES_FILE"
	done
}

IPTABLES_BUILD_FAMILY() {
	local FAMILY="$1"
	local RULES_FILE="$2"
	local TCP_CONN_LIMIT="$3"
	local TCP_SOURCE_RATE="$4"
	local TCP_SOURCE_BURST="$5"
	local TCP_SUBNET_RATE="$6"
	local TCP_SUBNET_BURST="$7"
	local TCP_SUBNET_MASK
	local TCP_SYN_SECONDS="${8}"
	local TCP_SYN_HITCOUNT="${9}"
	local SSH_CONN_LIMIT="${10}"
	local SSH_RATE="${11}"
	local SSH_BURST="${12}"
	local SSH_RECENT_SECONDS="${13}"
	local SSH_RECENT_HITCOUNT="${14}"
	local TCP_GLOBAL_RATE="${15}"
	local TCP_GLOBAL_BURST="${16}"
	local -a SSH_SOURCES=()
	local -a DNS_SERVERS=()
	local DNS_ALLOW_VALUE="$DNS_ALLOW_VALUE_GLOBAL"
	local DNS_ANY_VALUE="$DNS_ANY_VALUE_GLOBAL"
	local NTP_ALLOW_VALUE="$NTP_ALLOW_VALUE_GLOBAL"
	local GPG_HKP_ALLOW_VALUE="$GPG_HKP_ALLOW_VALUE_GLOBAL"
	local DHCP4_VALUE="$DHCP4_VALUE_GLOBAL"
	local DHCP6_VALUE="$DHCP6_VALUE_GLOBAL"
	local ICMP_ECHO_VALUE="$ICMP_ECHO_VALUE_GLOBAL"
	local LOG_DROPS_VALUE="$LOG_DROPS_VALUE_GLOBAL"
	local SSH_ENABLED="$SSH_ENABLED_GLOBAL"
	local SSH_PORT_VALUE="$SSH_PORT_VALUE_GLOBAL"
	local SOURCE
	case "$FAMILY" in
		4)
			SSH_SOURCES=("${SSH4_SOURCES[@]}")
			DNS_SERVERS=("${DNS4_SERVERS[@]}")
			TCP_SUBNET_MASK="$TCP_SUBNET_MASK4_GLOBAL"
			cat > "$RULES_FILE" <<'EOF4'
*filter
:INPUT DROP [0:0]
:FORWARD DROP [0:0]
:OUTPUT DROP [0:0]
:TCP_GUARD - [0:0]
:TCP_GUARD_DROP - [0:0]
:SSH_IN - [0:0]
:SSH_DROP - [0:0]
-A INPUT -i lo -j ACCEPT
-A OUTPUT -o lo -j ACCEPT
-A INPUT -s 127.0.0.0/8 ! -i lo -j DROP
-A INPUT -m conntrack --ctstate INVALID -j DROP
-A OUTPUT -m conntrack --ctstate INVALID -j DROP
-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
-A INPUT -p icmp --icmp-type fragmentation-needed -j ACCEPT
EOF4
			case "$DHCP4_VALUE" in
				YES)
					printf '%s\n' '-A INPUT -p udp --sport 67 --dport 68 -j ACCEPT' '-A OUTPUT -p udp --sport 68 --dport 67 -j ACCEPT' >> "$RULES_FILE"
					;;
			esac
			cat >> "$RULES_FILE" <<'EOF4'
-A INPUT -p icmp --icmp-type destination-unreachable -m conntrack --ctstate RELATED -j ACCEPT
-A INPUT -p icmp --icmp-type time-exceeded -m conntrack --ctstate RELATED -j ACCEPT
-A INPUT -p icmp --icmp-type parameter-problem -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p icmp --icmp-type destination-unreachable -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p icmp --icmp-type time-exceeded -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p icmp --icmp-type parameter-problem -m conntrack --ctstate RELATED -j ACCEPT
EOF4
			[[ "$ICMP_ECHO_VALUE" == YES ]] && printf '%s\n' '-A INPUT -p icmp --icmp-type echo-request -m limit --limit 5/second --limit-burst 10 -j ACCEPT' '-A OUTPUT -p icmp --icmp-type echo-request -j ACCEPT' >> "$RULES_FILE"
			;;
		6)
			SSH_SOURCES=("${SSH6_SOURCES[@]}")
			DNS_SERVERS=("${DNS6_SERVERS[@]}")
			TCP_SUBNET_MASK="$TCP_SUBNET_MASK6_GLOBAL"
			cat > "$RULES_FILE" <<'EOF6'
*filter
:INPUT DROP [0:0]
:FORWARD DROP [0:0]
:OUTPUT DROP [0:0]
:TCP_GUARD - [0:0]
:TCP_GUARD_DROP - [0:0]
:SSH_IN - [0:0]
:SSH_DROP - [0:0]
-A INPUT -i lo -j ACCEPT
-A OUTPUT -o lo -j ACCEPT
-A INPUT -s ::1/128 ! -i lo -j DROP
-A INPUT -p ipv6-icmp --icmpv6-type router-solicitation -s ::/128 -d ff02::2 -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type router-solicitation -s fe80::/10 -d ff02::2 -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type router-advertisement -s fe80::/10 -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type neighbor-solicitation -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type neighbor-advertisement -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type redirect -s fe80::/10 -m hl --hl-eq 255 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type 130 -s fe80::/10 -m hl --hl-eq 1 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type 131 -s fe80::/10 -m hl --hl-eq 1 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type 132 -s fe80::/10 -m hl --hl-eq 1 -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type 143 -s fe80::/10 -m hl --hl-eq 1 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type router-solicitation -m hl --hl-eq 255 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type neighbor-solicitation -m hl --hl-eq 255 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type neighbor-advertisement -m hl --hl-eq 255 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type 130 -m hl --hl-eq 1 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type 131 -m hl --hl-eq 1 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type 132 -m hl --hl-eq 1 -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type 143 -m hl --hl-eq 1 -j ACCEPT
-A INPUT -m conntrack --ctstate INVALID -j DROP
-A OUTPUT -m conntrack --ctstate INVALID -j DROP
-A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
-A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type packet-too-big -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type destination-unreachable -m conntrack --ctstate RELATED -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type time-exceeded -m conntrack --ctstate RELATED -j ACCEPT
-A INPUT -p ipv6-icmp --icmpv6-type parameter-problem -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type destination-unreachable -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type packet-too-big -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type time-exceeded -m conntrack --ctstate RELATED -j ACCEPT
-A OUTPUT -p ipv6-icmp --icmpv6-type parameter-problem -m conntrack --ctstate RELATED -j ACCEPT
EOF6
			case "$DHCP6_VALUE" in
				YES)
					printf '%s\n' '-A INPUT -p udp --sport 547 --dport 546 -j ACCEPT' '-A OUTPUT -p udp --sport 546 --dport 547 -j ACCEPT' >> "$RULES_FILE"
					;;
			esac
			[[ "$ICMP_ECHO_VALUE" == YES ]] && printf '%s\n' '-A INPUT -p ipv6-icmp --icmpv6-type echo-request -m limit --limit 5/second --limit-burst 10 -j ACCEPT' '-A OUTPUT -p ipv6-icmp --icmpv6-type echo-request -j ACCEPT' >> "$RULES_FILE"
			;;
		*)
			printf 'FATAL: Unsupported firewall address family: %s\n' "$FAMILY" >&2
			return 1
			;;
	esac
	IPTABLES_APPEND_TCP_GUARD "$RULES_FILE" "$FAMILY" "$TCP_CONN_LIMIT" "$TCP_SOURCE_RATE" "$TCP_SOURCE_BURST" "$TCP_SUBNET_RATE" "$TCP_SUBNET_BURST" "$TCP_SUBNET_MASK" "$TCP_SYN_SECONDS" "$TCP_SYN_HITCOUNT" "$LOG_DROPS_VALUE" "$TCP_GLOBAL_RATE" "$TCP_GLOBAL_BURST" || return 1
	case "$SSH_ENABLED" in
		YES)
			IPTABLES_APPEND_SSH_RULES "$RULES_FILE" "$SSH_PORT_VALUE" "$FAMILY" "$SSH_CONN_LIMIT" "$SSH_RATE" "$SSH_BURST" "$SSH_RECENT_SECONDS" "$SSH_RECENT_HITCOUNT" "$LOG_DROPS_VALUE" "${SSH_SOURCES[@]}" || return 1
			;;
	esac
	IPTABLES_APPEND_PORT_RULES "$RULES_FILE" INPUT "${PORT_IN_RULES[@]}" || return 1
	case "${DNS_ALLOW_VALUE}:${DNS_ANY_VALUE}" in
		YES:YES)
			printf '%s\n' '-A OUTPUT -p udp --dport 53 -m conntrack --ctstate NEW -j ACCEPT' '-A OUTPUT -p tcp --dport 53 -m conntrack --ctstate NEW -j ACCEPT' >> "$RULES_FILE"
			;;
		YES:NO)
			IPTABLES_APPEND_DNS_RULES "$RULES_FILE" "${DNS_SERVERS[@]}"
			;;
	esac
	[[ "$NTP_ALLOW_VALUE" == YES ]] && printf '%s\n' '-A OUTPUT -p udp --dport 123 -m conntrack --ctstate NEW -j ACCEPT' >> "$RULES_FILE"
	[[ "$GPG_HKP_ALLOW_VALUE" == YES ]] && printf '%s\n' '-A OUTPUT -p tcp --dport 11371 -m conntrack --ctstate NEW -j ACCEPT' >> "$RULES_FILE"
	IPTABLES_APPEND_PORT_RULES "$RULES_FILE" OUTPUT "${PORT_OUT_RULES[@]}" || return 1
	[[ "$LOG_DROPS_VALUE" == YES ]] && printf '%s\n' '-A INPUT -m limit --limit 5/min --limit-burst 10 -j LOG --log-prefix "PRE_FW_INPUT_DROP: " --log-level 4' '-A OUTPUT -m limit --limit 5/min --limit-burst 10 -j LOG --log-prefix "PRE_FW_OUTPUT_DROP: " --log-level 4' >> "$RULES_FILE"
	printf '%s\n' 'COMMIT' >> "$RULES_FILE"
}

IPTABLES_CONFIGURE_NETWORKMANAGER_DNS() {
	local NMCLI="$1"
	local ROUTES=""
	local LINK
	local DNS4_CSV
	local DNS6_CSV
	local IFS=,
	local -a LINKS=()
	local -a CONNECTED_LINKS=()
	local -a NM_SETTINGS=()
	"$NMCLI" general status >/dev/null 2>&1 || {
		printf '%s\n' 'FATAL: NetworkManager is not running; cannot configure its resolver file.' >&2
		return 1
	}
	DNS4_CSV="${DNS4_SERVERS[*]}"
	DNS6_CSV="${DNS6_SERVERS[*]}"
	NM_SETTINGS+=(ipv4.ignore-auto-dns yes ipv6.ignore-auto-dns yes)
	(( ${#DNS4_SERVERS[@]} == 0 )) || NM_SETTINGS+=(ipv4.dns "$DNS4_CSV")
	(( ${#DNS6_SERVERS[@]} == 0 )) || NM_SETTINGS+=(ipv6.dns "$DNS6_CSV")
	if command -v ip >/dev/null 2>&1; then
		ROUTES="$( { ip -o route show default 2>/dev/null; ip -6 -o route show default 2>/dev/null; } | awk '{ for (i = 1; i <= NF; i++) if ($i == "dev") { print $(i + 1); break } }' | sort -u )"
		[[ -z "$ROUTES" ]] || mapfile -t LINKS <<< "$ROUTES"
	fi
	if (( ${#LINKS[@]} == 0 )); then
		while IFS=: read -r LINK STATE; do
			[[ "$STATE" == connected* && "$LINK" != lo ]] && CONNECTED_LINKS+=("$LINK")
		done < <("$NMCLI" -t -f DEVICE,STATE device status 2>/dev/null)
		LINKS=("${CONNECTED_LINKS[@]}")
	fi
	(( ${#LINKS[@]} > 0 )) || {
		printf '%s\n' 'FATAL: NetworkManager has no connected network interface for DNS configuration.' >&2
		return 1
	}
	for LINK in "${LINKS[@]}"; do
		"$NMCLI" device modify "$LINK" "${NM_SETTINGS[@]}" || {
			printf 'FATAL: Could not configure NetworkManager DNS on %s.\n' "$LINK" >&2
			return 1
		}
	done
	printf 'Configured NetworkManager DNS with: %s %s\n' "${DNS4_SERVERS[*]}" "${DNS6_SERVERS[*]}"
}

IPTABLES_CONFIGURE_DNS() {
	local CONFIGURE_VALUE="$1"
	local IPV6_ENABLED="$2"
	local RESOLV_CONF="${PRE_IPTABLES_DNS_RESOLV_CONF_PATH:-/etc/resolv.conf}"
	local TARGET
	local TARGET_DIR
	local TEMP_FILE
	local SERVER
	local LINK
	local RESOLVECTL
	local ROUTES
	local -a SERVERS=()
	local -a LINKS=()
	[[ "$CONFIGURE_VALUE" == YES && "$DNS_ALLOW_VALUE_GLOBAL" == YES ]] || return 0
	SERVERS=("${DNS4_SERVERS[@]}")
	(( IPV6_ENABLED == 0 )) || SERVERS+=("${DNS6_SERVERS[@]}")
	[[ "$DNS_ANY_VALUE_GLOBAL" == YES && ${#SERVERS[@]} -eq 0 ]] && return 0
	(( ${#SERVERS[@]} > 0 )) || {
		printf '%s\n' 'FATAL: DNS resolver configuration is enabled but no usable DNS server is configured.' >&2
		return 1
	}
	[[ "$RESOLV_CONF" == /* ]] || {
		printf 'FATAL: DNS resolver path must be absolute: %s\n' "$RESOLV_CONF" >&2
		return 1
	}
	if [[ -L "$RESOLV_CONF" ]]; then
		TARGET="$(readlink -f -- "$RESOLV_CONF")" || return 1
		[[ -n "$TARGET" && -f "$TARGET" ]] || {
			printf 'FATAL: Cannot resolve DNS resolver symlink: %s\n' "$RESOLV_CONF" >&2
			return 1
		}
		case "$TARGET" in
			/run/resolvconf/resolv.conf)
				local RESOLVCONF
				RESOLVCONF="$(command -v resolvconf)" || {
					printf '%s\n' 'FATAL: openresolv manages /etc/resolv.conf but resolvconf is unavailable.' >&2
					return 1
				}
				{
					for SERVER in "${SERVERS[@]}"; do printf 'nameserver %s\n' "$SERVER"; done
				} | "$RESOLVCONF" -x -m 0 -a pre-iptables || {
					printf '%s\n' 'FATAL: Could not register the PRE firewall DNS servers with openresolv.' >&2
					return 1
				}
				printf 'Configured openresolv with: %s\n' "${SERVERS[*]}"
				return 0
				;;
			/run/NetworkManager/resolv.conf|/run/NetworkManager/no-stub-resolv.conf)
				local NMCLI
				NMCLI="$(command -v nmcli)" || {
					printf '%s\n' 'FATAL: NetworkManager manages /etc/resolv.conf but nmcli is unavailable.' >&2
					return 1
				}
				IPTABLES_CONFIGURE_NETWORKMANAGER_DNS "$NMCLI"
				return $?
				;;
			/run/systemd/resolve/stub-resolv.conf|/run/systemd/resolve/resolv.conf)
				local NMCLI
				NMCLI="$(command -v nmcli 2>/dev/null || true)"
				[[ -z "$NMCLI" ]] || ! "$NMCLI" general status >/dev/null 2>&1 || {
					IPTABLES_CONFIGURE_NETWORKMANAGER_DNS "$NMCLI"
					return $?
				}
				RESOLVECTL="$(command -v resolvectl)" || {
					printf '%s\n' 'FATAL: /etc/resolv.conf is managed by systemd-resolved but resolvectl is unavailable.' >&2
					return 1
				}
				"$RESOLVECTL" status >/dev/null 2>&1 || {
					printf '%s\n' 'FATAL: systemd-resolved is not available; cannot configure its DNS servers safely.' >&2
					return 1
				}
				if command -v ip >/dev/null 2>&1; then
					ROUTES="$( { ip -o route show default 2>/dev/null; ip -6 -o route show default 2>/dev/null; } | awk '{ for (i = 1; i <= NF; i++) if ($i == "dev") { print $(i + 1); break } }' | sort -u )"
					[[ -z "$ROUTES" ]] || mapfile -t LINKS <<< "$ROUTES"
				fi
				if (( ${#LINKS[@]} == 0 )); then
					local INDEX
					local NIC_VARIABLE
					for (( INDEX = 1; INDEX <= NUM_NICS; INDEX += 1 )); do
						NIC_VARIABLE="NIC${INDEX}"
						LINK="${!NIC_VARIABLE}"
						[[ -n "$LINK" ]] && LINKS+=("$LINK")
					done
				fi
				(( ${#LINKS[@]} > 0 )) || {
					printf '%s\n' 'FATAL: No network interface was found for systemd-resolved DNS configuration.' >&2
					return 1
				}
				for LINK in "${LINKS[@]}"; do
					"$RESOLVECTL" dns "$LINK" "${SERVERS[@]}" || {
						printf 'FATAL: Could not configure systemd-resolved DNS on %s.\n' "$LINK" >&2
						return 1
					}
					"$RESOLVECTL" domain "$LINK" '~.' || {
						printf 'FATAL: Could not set the default DNS route on %s.\n' "$LINK" >&2
						return 1
					}
				done
				printf 'Configured systemd-resolved with: %s\n' "${SERVERS[*]}"
				return 0
				;;
			*)
				printf 'FATAL: Unsupported resolver symlink target: %s. Set PRE_IPTABLES_DNS_CONFIGURE_RESOLV_CONF=NO or configure its manager explicitly.\n' "$TARGET" >&2
				return 1
				;;
		esac
	else
		TARGET="$RESOLV_CONF"
	fi
	[[ -f "$TARGET" || ! -e "$TARGET" ]] || {
		printf 'FATAL: DNS resolver target is not a regular file: %s\n' "$TARGET" >&2
		return 1
	}
	TARGET_DIR="$(dirname -- "$TARGET")" || return 1
	[[ -d "$TARGET_DIR" ]] || {
		printf 'FATAL: DNS resolver directory does not exist: %s\n' "$TARGET_DIR" >&2
		return 1
	}
	TEMP_FILE="$(mktemp "$TARGET_DIR/.resolv.conf.XXXXXX")" || return 1
	{
		for SERVER in "${SERVERS[@]}"; do printf 'nameserver %s\n' "$SERVER"; done
		[[ ! -f "$TARGET" ]] || awk '$1 != "nameserver" { print }' "$TARGET"
	} > "$TEMP_FILE" || {
		rm -f -- "$TEMP_FILE"
		return 1
	}
	if [[ -f "$TARGET" ]]; then
		chmod --reference="$TARGET" "$TEMP_FILE" || { rm -f -- "$TEMP_FILE"; return 1; }
		chown --reference="$TARGET" "$TEMP_FILE" || { rm -f -- "$TEMP_FILE"; return 1; }
	else
		chmod 644 "$TEMP_FILE" || { rm -f -- "$TEMP_FILE"; return 1; }
	fi
	mv -f -- "$TEMP_FILE" "$TARGET" || { rm -f -- "$TEMP_FILE"; return 1; }
	printf 'Configured %s with: %s\n' "$RESOLV_CONF" "${SERVERS[*]}"
}

IPTABLES_RESTORE_WITH_TIMEOUT() {
	local RESTORE="$1"
	local LABEL="$2"
	local RULES_FILE="$3"
	local STATUS
	shift 3

	printf '%s...\n' "$LABEL"

	if timeout --signal=TERM --kill-after=5s 30s "$RESTORE" --wait 5 "$@" < "$RULES_FILE"; then
		return 0
	else
		STATUS=$?
	fi

	if (( STATUS == 124 || STATUS == 137 )); then
		printf 'FATAL: %s timed out after 30 seconds.\n' "$LABEL" >&2
	else
		printf 'FATAL: %s failed with exit status %s.\n' "$LABEL" "$STATUS" >&2
	fi

	return "$STATUS"
}

IPTABLES_RUN() {
	command -v timeout >/dev/null 2>&1 || {
		printf '%s\n' 'FATAL: timeout is required but unavailable.' >&2
		return 1
	}
	local TMPDIR_RULES="$1"
	local RESTORE4
	local RESTORE6=""
	local SAVE4
	local SAVE6=""
	local IPV6_ENABLED=0
	local IPV6_DISABLED=""
	local SSH_ENABLED="${PRE_IPTABLES_SSH_ENABLE:-YES}"
	local SSH_ENABLED_GLOBAL="${PRE_IPTABLES_SSH_ENABLE:-YES}"
	local SSH_PORT_VALUE="${PRE_IPTABLES_SSH_PORT:-22}"
	local SSH_PORT_VALUE_GLOBAL="${PRE_IPTABLES_SSH_PORT:-22}"
	local SSH_ACCESS_MODE_VALUE="${PRE_IPTABLES_SSH_ACCESS_MODE:-LOCAL}"
	local DNS_ALLOW_VALUE_GLOBAL="${PRE_IPTABLES_DNS_ALLOW_OUT:-YES}"
	local DNS_ANY_VALUE_GLOBAL="${PRE_IPTABLES_DNS_ALLOW_ANY:-NO}"
	local DNS_CONFIGURE_VALUE="${PRE_IPTABLES_DNS_CONFIGURE_RESOLV_CONF:-YES}"
	local NTP_ALLOW_VALUE_GLOBAL="${PRE_IPTABLES_NTP_ALLOW_OUT:-YES}"
	local GPG_HKP_ALLOW_VALUE_GLOBAL="${PRE_IPTABLES_GPG_HKP_ALLOW_OUT:-NO}"
	local DHCP4_VALUE_GLOBAL="${PRE_IPTABLES_DHCP4_ENABLE:-YES}"
	local DHCP6_VALUE_GLOBAL="${PRE_IPTABLES_DHCP6_ENABLE:-YES}"
	local ICMP_ECHO_VALUE_GLOBAL="${PRE_IPTABLES_ICMP_ECHO:-YES}"
	local LOG_DROPS_VALUE_GLOBAL="${PRE_IPTABLES_LOG_DROPS:-YES}"
	local TCP_CONN_LIMIT="${PRE_IPTABLES_TCP_MAX_CONN_PER_SOURCE:-20}"
	local TCP_SOURCE_RATE="${PRE_IPTABLES_TCP_NEW_PER_SOURCE_RATE:-600/min}"
	local TCP_SOURCE_BURST="${PRE_IPTABLES_TCP_NEW_PER_SOURCE_BURST:-200}"
	local TCP_SUBNET_RATE="${PRE_IPTABLES_TCP_NEW_PER_SUBNET_RATE:-3000/min}"
	local TCP_SUBNET_BURST="${PRE_IPTABLES_TCP_NEW_PER_SUBNET_BURST:-1000}"
	local TCP_SUBNET_MASK4_GLOBAL="${PRE_IPTABLES_TCP_SUBNET_IPV4_MASK:-24}"
	local TCP_SUBNET_MASK6_GLOBAL="${PRE_IPTABLES_TCP_SUBNET_IPV6_MASK:-64}"
	local TCP_SYN_SECONDS="${PRE_IPTABLES_TCP_SYN_FLOOD_SECONDS:-10}"
	local TCP_SYN_HITCOUNT="${PRE_IPTABLES_TCP_SYN_FLOOD_HITCOUNT:-20}"
	local TCP_GLOBAL_RATE="${PRE_IPTABLES_TCP_NEW_GLOBAL_RATE:-100/sec}"
	local TCP_GLOBAL_BURST="${PRE_IPTABLES_TCP_NEW_GLOBAL_BURST:-1000}"
	local SSH_CONN_LIMIT="${PRE_IPTABLES_SSH_MAX_CONN_PER_SOURCE:-3}"
	local SSH_RATE="${PRE_IPTABLES_SSH_NEW_PER_SOURCE_RATE:-4/min}"
	local SSH_BURST="${PRE_IPTABLES_SSH_NEW_PER_SOURCE_BURST:-3}"
	local SSH_RECENT_SECONDS="${PRE_IPTABLES_SSH_RECENT_SECONDS:-600}"
	local SSH_RECENT_HITCOUNT="${PRE_IPTABLES_SSH_RECENT_HITCOUNT:-4}"
	local SOURCE
	local SERVER
	local RULE
	local PARSED
	local PORT
	local PROTOCOL
	local KEY
	local EXTRA
	local -a LOCAL4=()
	local -a LOCAL4_EXTRA=()
	local -a REMOTE4=()
	local -a LOCAL6=()
	local -a LOCAL6_EXTRA=()
	local -a REMOTE6=()
	local -a SSH4_SOURCES=()
	local -a SSH6_SOURCES=()
	local -a PORT_IN_RULES=()
	local -a PORT_OUT_RULES=()
	local -a DNS4_SERVERS=()
	local -a DNS6_SERVERS=()
	local -a YES_NO_VALUES=()
	local RULES4="$TMPDIR_RULES/rules.v4"
	local RULES6="$TMPDIR_RULES/rules.v6"
	local BACKUP4="$TMPDIR_RULES/backup.v4"
	local BACKUP6="$TMPDIR_RULES/backup.v6"
	local SSH_SOURCE_COUNT
	IPTABLES_DETECT_NICS
	printf 'Detected %s non-loopback network interface(s); policy covers all interfaces.\n' "$NUM_NICS"
	RESTORE4="$(command -v iptables-restore)" || {
		printf '%s\n' 'FATAL: iptables-restore is not available.' >&2
		return 1
	}
	SAVE4="$(command -v iptables-save)" || {
		printf '%s\n' 'FATAL: iptables-save is not available.' >&2
		return 1
	}
	[[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && IPV6_DISABLED="$(< /proc/sys/net/ipv6/conf/all/disable_ipv6)"
	case "$IPV6_DISABLED" in
		1)
			IPV6_ENABLED=0
			;;
		0)
			RESTORE6="$(command -v ip6tables-restore)" || {
				printf '%s\n' 'FATAL: IPv6 is enabled but ip6tables-restore is not available.' >&2
				return 1
			}
			IPV6_ENABLED=1
			;;
		"")
			RESTORE6="$(command -v ip6tables-restore)" || {
				printf '%s\n' 'FATAL: Cannot determine IPv6 state and ip6tables-restore is unavailable.' >&2
				return 1
			}
			IPV6_ENABLED=1
			;;
		*)
			printf 'FATAL: Invalid IPv6 disable state: %s\n' "$IPV6_DISABLED" >&2
			return 1
			;;
	esac
	if (( IPV6_ENABLED )); then
		SAVE6="$(command -v ip6tables-save)" || {
			printf '%s\n' 'FATAL: IPv6 is enabled but ip6tables-save is not available.' >&2
			return 1
		}
	fi
	SSH_ENABLED="${SSH_ENABLED^^}"
	SSH_ENABLED_GLOBAL="$SSH_ENABLED"
	DNS_ALLOW_VALUE_GLOBAL="${DNS_ALLOW_VALUE_GLOBAL^^}"
	DNS_ANY_VALUE_GLOBAL="${DNS_ANY_VALUE_GLOBAL^^}"
	DNS_CONFIGURE_VALUE="${DNS_CONFIGURE_VALUE^^}"
	NTP_ALLOW_VALUE_GLOBAL="${NTP_ALLOW_VALUE_GLOBAL^^}"
	GPG_HKP_ALLOW_VALUE_GLOBAL="${GPG_HKP_ALLOW_VALUE_GLOBAL^^}"
	DHCP4_VALUE_GLOBAL="${DHCP4_VALUE_GLOBAL^^}"
	DHCP6_VALUE_GLOBAL="${DHCP6_VALUE_GLOBAL^^}"
	ICMP_ECHO_VALUE_GLOBAL="${ICMP_ECHO_VALUE_GLOBAL^^}"
	LOG_DROPS_VALUE_GLOBAL="${LOG_DROPS_VALUE_GLOBAL^^}"
	SSH_ACCESS_MODE_VALUE="${SSH_ACCESS_MODE_VALUE^^}"
	YES_NO_VALUES=("$SSH_ENABLED" "$DNS_ALLOW_VALUE_GLOBAL" "$DNS_ANY_VALUE_GLOBAL" "$DNS_CONFIGURE_VALUE" "$NTP_ALLOW_VALUE_GLOBAL" "$GPG_HKP_ALLOW_VALUE_GLOBAL" "$DHCP4_VALUE_GLOBAL" "$DHCP6_VALUE_GLOBAL" "$ICMP_ECHO_VALUE_GLOBAL" "$LOG_DROPS_VALUE_GLOBAL")
	for KEY in "${YES_NO_VALUES[@]}"; do
		case "$KEY" in
			YES|NO)
				;;
			*)
				printf 'FATAL: Expected YES or NO, got: %s\n' "$KEY" >&2
				return 1
				;;
		esac
	done
	case "$SSH_ACCESS_MODE_VALUE" in
		LOCAL|REMOTE|BOTH)
			;;
		*)
			printf 'FATAL: PRE_IPTABLES_SSH_ACCESS_MODE must be LOCAL, REMOTE, or BOTH, got: %s\n' "$SSH_ACCESS_MODE_VALUE" >&2
			return 1
			;;
	esac
	IPTABLES_VALIDATE_UINT "$TCP_CONN_LIMIT" 1 1000000 && IPTABLES_VALIDATE_UINT "$TCP_SOURCE_BURST" 1 1000000 && IPTABLES_VALIDATE_UINT "$TCP_SUBNET_BURST" 1 1000000 && IPTABLES_VALIDATE_UINT "$TCP_SUBNET_MASK4_GLOBAL" 1 32 && IPTABLES_VALIDATE_UINT "$TCP_SUBNET_MASK6_GLOBAL" 1 128 && IPTABLES_VALIDATE_UINT "$TCP_SYN_SECONDS" 1 86400 && IPTABLES_VALIDATE_UINT "$TCP_SYN_HITCOUNT" 1 255 && IPTABLES_VALIDATE_UINT "$TCP_GLOBAL_BURST" 1 1000000 && IPTABLES_VALIDATE_RATE "$TCP_SOURCE_RATE" && IPTABLES_VALIDATE_RATE "$TCP_SUBNET_RATE" && IPTABLES_VALIDATE_RATE "$TCP_GLOBAL_RATE" || {
		printf '%s\n' 'FATAL: Invalid general TCP connection-limit configuration.' >&2
		return 1
	}
	IPTABLES_VALIDATE_UINT "$SSH_CONN_LIMIT" 1 1000000 && IPTABLES_VALIDATE_UINT "$SSH_BURST" 1 1000000 && IPTABLES_VALIDATE_UINT "$SSH_RECENT_SECONDS" 1 86400 && IPTABLES_VALIDATE_UINT "$SSH_RECENT_HITCOUNT" 1 255 && IPTABLES_VALIDATE_RATE "$SSH_RATE" || {
		printf '%s\n' 'FATAL: Invalid SSH connection-limit configuration.' >&2
		return 1
	}
	PARSED="$(IPTABLES_PARSE_PORT_RULE "${SSH_PORT_VALUE}/tcp")" || return 1
	read -r SSH_PORT_VALUE EXTRA <<< "$PARSED"
	SSH_PORT_VALUE_GLOBAL="$SSH_PORT_VALUE"
	case "$SSH_ACCESS_MODE_VALUE" in
		LOCAL)
			read -r -a LOCAL4 <<< "${PRE_IPTABLES_SSH_LOCAL_IPV4_IN-10.0.0.0/8 172.16.0.0/12 192.168.0.0/16}"
			read -r -a LOCAL4_EXTRA <<< "${PRE_IPTABLES_SSH_LOCAL_IPV4_EXTRA_IN:-}"
			read -r -a LOCAL6 <<< "${PRE_IPTABLES_SSH_LOCAL_IPV6_IN-fc00::/7}"
			read -r -a LOCAL6_EXTRA <<< "${PRE_IPTABLES_SSH_LOCAL_IPV6_EXTRA_IN:-}"
			SSH4_SOURCES=("${LOCAL4[@]}" "${LOCAL4_EXTRA[@]}")
			SSH6_SOURCES=("${LOCAL6[@]}" "${LOCAL6_EXTRA[@]}")
			;;
		REMOTE)
			read -r -a REMOTE4 <<< "${PRE_IPTABLES_SSH_REMOTE_IPV4_IN:-}"
			read -r -a REMOTE6 <<< "${PRE_IPTABLES_SSH_REMOTE_IPV6_IN:-}"
			SSH4_SOURCES=("${REMOTE4[@]}")
			SSH6_SOURCES=("${REMOTE6[@]}")
			;;
		BOTH)
			read -r -a LOCAL4 <<< "${PRE_IPTABLES_SSH_LOCAL_IPV4_IN-10.0.0.0/8 172.16.0.0/12 192.168.0.0/16}"
			read -r -a LOCAL4_EXTRA <<< "${PRE_IPTABLES_SSH_LOCAL_IPV4_EXTRA_IN:-}"
			read -r -a REMOTE4 <<< "${PRE_IPTABLES_SSH_REMOTE_IPV4_IN:-}"
			read -r -a LOCAL6 <<< "${PRE_IPTABLES_SSH_LOCAL_IPV6_IN-fc00::/7}"
			read -r -a LOCAL6_EXTRA <<< "${PRE_IPTABLES_SSH_LOCAL_IPV6_EXTRA_IN:-}"
			read -r -a REMOTE6 <<< "${PRE_IPTABLES_SSH_REMOTE_IPV6_IN:-}"
			SSH4_SOURCES=("${LOCAL4[@]}" "${LOCAL4_EXTRA[@]}" "${REMOTE4[@]}")
			SSH6_SOURCES=("${LOCAL6[@]}" "${LOCAL6_EXTRA[@]}" "${REMOTE6[@]}")
			;;
	esac
	for SOURCE in "${SSH4_SOURCES[@]}"; do
		IPTABLES_VALIDATE_IPV4_CIDR "$SOURCE" || {
			printf 'FATAL: Invalid IPv4 SSH source CIDR: %s\n' "$SOURCE" >&2
			return 1
		}
	done
	for SOURCE in "${SSH6_SOURCES[@]}"; do
		IPTABLES_VALIDATE_IPV6_CIDR "$SOURCE" || {
			printf 'FATAL: Invalid IPv6 SSH source CIDR: %s\n' "$SOURCE" >&2
			return 1
		}
	done
	SSH_SOURCE_COUNT=${#SSH4_SOURCES[@]}
	(( IPV6_ENABLED == 0 )) || SSH_SOURCE_COUNT=$((SSH_SOURCE_COUNT + ${#SSH6_SOURCES[@]}))
	[[ "$SSH_ENABLED" == YES && $SSH_SOURCE_COUNT -eq 0 ]] && {
		printf '%s\n' 'FATAL: SSH is enabled but no permitted source is configured or detected. Refusing to apply a firewall that would block SSH.' >&2
		return 1
	}
	read -r -a PORT_IN_RULES <<< "${PRE_IPTABLES_ALLOW_PORT_IN:-}"
	read -r -a PORT_OUT_RULES <<< "${PRE_IPTABLES_ALLOW_PORT_OUT-80/tcp 443/tcp 873/tcp}"
	for RULE in "${PORT_IN_RULES[@]}"; do
		PARSED="$(IPTABLES_PARSE_PORT_RULE "$RULE")" || return 1
		read -r PORT PROTOCOL <<< "$PARSED"
		[[ "$PROTOCOL" == tcp && "$PORT" == "$SSH_PORT_VALUE" ]] && {
			printf 'FATAL: Manage SSH port %s/tcp through PRE_IPTABLES_SSH_ENABLE and its source allowlists.\n' "$SSH_PORT_VALUE" >&2
			return 1
		}
	done
	for RULE in "${PORT_OUT_RULES[@]}"; do
		PARSED="$(IPTABLES_PARSE_PORT_RULE "$RULE")" || return 1
		read -r PORT PROTOCOL <<< "$PARSED"
		case "$PORT/$PROTOCOL" in
			53/tcp|53/udp|123/udp|11371/tcp)
				printf 'FATAL: Manage outbound %s through its dedicated PRE_IPTABLES setting.\n' "$PORT/$PROTOCOL" >&2
				return 1
				;;
		esac
	done
	read -r -a DNS4_SERVERS <<< "${PRE_IPTABLES_DNS_SERVERS_IPV4-1.1.1.2 1.0.0.2}"
	read -r -a DNS6_SERVERS <<< "${PRE_IPTABLES_DNS_SERVERS_IPV6-2606:4700:4700::1112 2606:4700:4700::1002}"
	(( IPV6_ENABLED )) || DNS6_SERVERS=()
	for SERVER in "${DNS4_SERVERS[@]}"; do
		IPTABLES_VALIDATE_IPV4_CIDR "${SERVER}/32" || {
			printf 'FATAL: Invalid IPv4 DNS server: %s\n' "$SERVER" >&2
			return 1
		}
	done
	for SERVER in "${DNS6_SERVERS[@]}"; do
		IPTABLES_VALIDATE_IPV6_CIDR "${SERVER}/128" || {
			printf 'FATAL: Invalid IPv6 DNS server: %s\n' "$SERVER" >&2
			return 1
		}
	done
	[[ "$DNS_ALLOW_VALUE_GLOBAL" == YES && "$DNS_ANY_VALUE_GLOBAL" == NO && ${#DNS4_SERVERS[@]} -eq 0 && ${#DNS6_SERVERS[@]} -eq 0 ]] && {
		printf '%s\n' 'FATAL: DNS is enabled but no DNS server is configured and DNS_ALLOW_ANY is NO.' >&2
		return 1
	}
	IPTABLES_BUILD_FAMILY 4 "$RULES4" "$TCP_CONN_LIMIT" "$TCP_SOURCE_RATE" "$TCP_SOURCE_BURST" "$TCP_SUBNET_RATE" "$TCP_SUBNET_BURST" "$TCP_SYN_SECONDS" "$TCP_SYN_HITCOUNT" "$SSH_CONN_LIMIT" "$SSH_RATE" "$SSH_BURST" "$SSH_RECENT_SECONDS" "$SSH_RECENT_HITCOUNT" "$TCP_GLOBAL_RATE" "$TCP_GLOBAL_BURST" || return 1
	(( IPV6_ENABLED == 0 )) || IPTABLES_BUILD_FAMILY 6 "$RULES6" "$TCP_CONN_LIMIT" "$TCP_SOURCE_RATE" "$TCP_SOURCE_BURST" "$TCP_SUBNET_RATE" "$TCP_SUBNET_BURST" "$TCP_SYN_SECONDS" "$TCP_SYN_HITCOUNT" "$SSH_CONN_LIMIT" "$SSH_RATE" "$SSH_BURST" "$SSH_RECENT_SECONDS" "$SSH_RECENT_HITCOUNT" "$TCP_GLOBAL_RATE" "$TCP_GLOBAL_BURST" || return 1
	"$SAVE4" -t filter > "$BACKUP4" && [[ -s "$BACKUP4" ]] || {
		printf '%s\n' 'FATAL: Could not back up the active IPv4 filter rules.' >&2
		return 1
	}
	(( IPV6_ENABLED == 0 )) || { "$SAVE6" -t filter > "$BACKUP6" && [[ -s "$BACKUP6" ]]; } || {
		printf '%s\n' 'FATAL: Could not back up the active IPv6 filter rules.' >&2
		return 1
	}
	printf '%s\n' 'WARNING: This setup replaces the complete IPv4 filter table and, when enabled, the complete IPv6 filter table.' 'WARNING: Do not run it alongside UFW, firewalld, Docker-managed filter rules, or another filter-table owner.' >&2

	IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE4" "Validating IPv4 firewall rules" "$RULES4" --test --verbose || {
		printf '%s\n' 'FATAL: IPv4 rules failed validation; active firewall was not changed.' >&2
		return 1
	}

	(( IPV6_ENABLED == 0 )) || IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE6" "Validating IPv6 firewall rules" "$RULES6" --test --verbose || {
		printf '%s\n' 'FATAL: IPv6 rules failed validation; active firewall was not changed.' >&2
		return 1
	}

	IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE4" "Applying IPv4 firewall rules" "$RULES4" || {
		printf '%s\n' 'FATAL: Could not apply IPv4 firewall rules; attempting rollback.' >&2
		IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE4" "Rolling back IPv4 firewall rules" "$BACKUP4" || printf '%s\n' 'CRITICAL: IPv4 rollback failed; inspect iptables-save immediately.' >&2
		return 1
	}

	if (( IPV6_ENABLED )); then
		IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE6" "Applying IPv6 firewall rules" "$RULES6" || {
			printf '%s\n' 'FATAL: Could not apply IPv6 firewall rules; attempting rollback.' >&2
			IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE4" "Rolling back IPv4 firewall rules" "$BACKUP4" || printf '%s\n' 'CRITICAL: IPv4 rollback failed; inspect iptables-save immediately.' >&2
			IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE6" "Rolling back IPv6 firewall rules" "$BACKUP6" || printf '%s\n' 'CRITICAL: IPv6 rollback failed; inspect ip6tables-save immediately.' >&2
			return 1
		}
	fi

	printf '%s\n' 'Configuring DNS resolver...'

	if ! IPTABLES_CONFIGURE_DNS "$DNS_CONFIGURE_VALUE" "$IPV6_ENABLED"; then
		printf '%s\n' 'FATAL: DNS resolver configuration failed; attempting firewall rollback.' >&2
		IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE4" "Rolling back IPv4 firewall rules" "$BACKUP4" || printf '%s\n' 'CRITICAL: IPv4 rollback failed; inspect iptables-save immediately.' >&2
		(( IPV6_ENABLED == 0 )) || IPTABLES_RESTORE_WITH_TIMEOUT "$RESTORE6" "Rolling back IPv6 firewall rules" "$BACKUP6" || printf '%s\n' 'CRITICAL: IPv6 rollback failed; inspect ip6tables-save immediately.' >&2
		return 1
	fi
	printf '%s\n' 'IPv4 filter policy applied.'
	(( IPV6_ENABLED )) && printf '%s\n' 'IPv6 filter policy applied.' || printf '%s\n' 'IPv6 is disabled; no IPv6 rules were applied.'
	printf 'SSH enabled: %s; access mode: %s; port: %s/tcp; allowed source entries: %s\n' "$SSH_ENABLED" "$SSH_ACCESS_MODE_VALUE" "$SSH_PORT_VALUE" "$SSH_SOURCE_COUNT"
	printf 'TCP guard: %s concurrent connections/source; %s/source; %s/subnet.\n' "$TCP_CONN_LIMIT" "$TCP_SOURCE_RATE" "$TCP_SUBNET_RATE"
	printf '%s\n' 'IPv4 filter rules:'
	"$SAVE4" -t filter || return 1
	case "$IPV6_ENABLED" in
		1)
			printf '%s\n' 'IPv6 filter rules:'
			"$SAVE6" -t filter || return 1
			;;
	esac
	return 0
}

IPTABLES() {
	local TMPDIR_RULES
	local RUN_STATUS=0
	local DIAGNOSTIC_STATUS=0

	TMPDIR_RULES="$(mktemp -d)" || {
		printf '%s\n' 'FATAL: Unable to create temporary rules directory.' >&2
		return 1
	}

	chmod 700 "$TMPDIR_RULES" || {
		rm -rf -- "$TMPDIR_RULES"
		return 1
	}

	IPTABLES_RUN "$TMPDIR_RULES" || RUN_STATUS=$?

	printf '%s\n' 'Diagnostic: Listing active IPv4 firewall rules...'

	timeout --signal=TERM --kill-after=5s 30s iptables -L -n -v || DIAGNOSTIC_STATUS=$?

	if (( RUN_STATUS != 0 )); then
		printf 'FATAL: IPTABLES_RUN failed with status %s.\n' "$RUN_STATUS" >&2
	elif (( DIAGNOSTIC_STATUS != 0 )); then
		printf 'WARNING: IPv4 firewall diagnostics failed with status %s.\n' "$DIAGNOSTIC_STATUS" >&2
	fi

	rm -rf -- "$TMPDIR_RULES"

	(( RUN_STATUS == 0 )) || return "$RUN_STATUS"
	return "$DIAGNOSTIC_STATUS"
}
