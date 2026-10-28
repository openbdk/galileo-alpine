# mkimg.galileo.sh — aports mkimage profile: Galileo Alpine (openBDK)
#
# The stock Alpine "standard" ISO, plus what a RAM-only bankonOS/openBDK
# node needs, all on the ISO so it boots and provisions offline. Booted,
# Alpine's init runs diskless: the root is a tmpfs, the apks below are
# installed into RAM from the ISO, and the overlay (genapkovl-galileo.sh)
# is applied on top. Nothing is written to any disk unless `lbu commit`.

profile_galileo() {
	profile_standard
	title="Galileo Alpine"
	desc="bankonOS Galileo on Alpine, for openBDK.
		RAM-only (diskless), amnesic, serial console.
		Bitcoin Core and Foundry via the Chomsky build line."
	profile_abbrev="galileo"
	image_ext="iso"
	arch="x86_64"
	output_format="iso"
	hostname="galileo"
	# serial console as well as the screen (headless boxes, VMs);
	# init_on_free=1 zeroes every freed page (amnesia at the kernel level)
	syslinux_serial="0 115200"
	kernel_cmdline="console=tty0 console=ttyS0,115200 init_on_free=1 slab_nomerge page_alloc.shuffle=1"
	apks="$apks
		bash coreutils util-linux util-linux-misc procps-ng findutils grep sed gawk
		doas shadow git curl jq ca-certificates
		zram-init zstd lz4 xz bzip2 lzop squashfs-tools
		stress-ng sysbench openssl
		net-tools iproute2 iputils traceroute mtr ethtool bind-tools tcpdump nftables
		tor torsocks cryptsetup macchanger
		bitcoin bitcoin-cli
		python3 aria2
		newt tar
		"
	apkovl="genapkovl-galileo.sh"
}

# ── Ignition: the boot menu offers bankonOS Build O, Oppenheimer, from the key ──
# Each entry is the same kernel with one more word on its command line; galileo-firstboot reads it.
# The key is any attached filesystem with bankonOS/deploy/ignition.sh (see /usr/local/sbin/ignition-key).
#   lts       Galileo (core)                  the RAM system
#   complete  Galileo complete                galileo=complete: the complete set from the ISO, offline
#   ignition  Ignition: Oppenheimer complete  ignition=complete: every module Alpine can run, from the key
#   choose    Ignition: choose modules        ignition=choose: the chooser, at the console login
#   plan      Ignition: plan                  ignition=plan: the order, written to /var/log/ignition.log
galileo_boot_entries() {   # label|title|extra kernel words
	echo "lts|Galileo (core)|"
	echo "complete|Galileo complete|galileo=complete"
	echo "ignition|Ignition: Oppenheimer complete|ignition=complete"
	echo "choose|Ignition: choose modules|ignition=choose"
	echo "plan|Ignition: plan|ignition=plan"
}

syslinux_gen_config() {
	local _f="${kernel_flavors%% *}" _initrd _p _label _title _extra
	_initrd="/boot/initramfs-$_f"
	for _p in $initrd_ucode; do _initrd="$_p,$_initrd"; done
	[ -z "$syslinux_serial" ] || echo "SERIAL $syslinux_serial"
	echo "TIMEOUT 50"
	echo "PROMPT 1"
	echo "DEFAULT lts"
	echo "SAY Galileo Alpine (openBDK) with Ignition: type a label and Enter, or wait for lts"
	galileo_boot_entries | while IFS='|' read -r _label _title _extra; do
		echo "SAY   $_label  $_title"
	done
	galileo_boot_entries | while IFS='|' read -r _label _title _extra; do
		cat <<- EOF

		LABEL $_label
			MENU LABEL $_title
			KERNEL /boot/vmlinuz-$_f
			INITRD $_initrd
			APPEND $initfs_cmdline $kernel_cmdline $_extra
		EOF
	done
}

grub_gen_config() {
	local _f="${kernel_flavors%% *}" _initrd _p _label _title _extra
	_initrd="/boot/initramfs-$_f"
	for _p in $initrd_ucode; do _initrd="$_p $_initrd"; done
	echo "set timeout=5"
	galileo_boot_entries | while IFS='|' read -r _label _title _extra; do
		cat <<- EOF

		menuentry "$_title" {
			linux	/boot/vmlinuz-$_f $initfs_cmdline $kernel_cmdline $_extra
			initrd	$_initrd
		}
		EOF
	done
}
