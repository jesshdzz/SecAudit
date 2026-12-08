# shellcheck shell=sh
# Módulo 2 — Permisos de archivos. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: PRM-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="Permisos de archivos"
MOD_NAME=permisos

# Raíces a escanear (separadas por espacio). Vacío = / más /usr /var /home /opt /srv
# cuando son particiones separadas. Sobreescribible para pruebas.
PRM_SCAN_ROOTS=${PRM_SCAN_ROOTS:-}
PRM_MAX_SHOW=10

# Binarios SUID/SGID esperados en Fedora, Ubuntu y Debian (x86_64).
# PRM_SUID_EXTRA permite agregar rutas propias separadas por espacios.
PRM_SUID_WHITELIST="
/usr/bin/at /usr/bin/chage /usr/bin/chfn /usr/bin/chsh /usr/bin/crontab
/usr/bin/expiry /usr/bin/fusermount /usr/bin/fusermount3 /usr/bin/gpasswd
/usr/bin/mount /usr/bin/newgrp /usr/bin/passwd /usr/bin/pkexec /usr/bin/su
/usr/bin/sudo /usr/bin/umount /usr/bin/wall /usr/bin/write /usr/bin/write.ul
/usr/bin/ssh-agent /usr/bin/dotlockfile /usr/bin/bsd-write /usr/bin/staprun
/usr/sbin/unix_chkpwd /usr/sbin/pam_extrausers_chkpwd /usr/sbin/pam_timestamp_check /usr/sbin/userhelper
/usr/sbin/mount.nfs /usr/sbin/grub2-set-bootflag /usr/sbin/pppd
/usr/sbin/exim4 /usr/sbin/postdrop /usr/sbin/postqueue
/usr/lib/dbus-1.0/dbus-daemon-launch-helper /usr/libexec/dbus-1/dbus-daemon-launch-helper
/usr/lib/openssh/ssh-keysign /usr/libexec/openssh/ssh-keysign
/usr/lib/polkit-1/polkit-agent-helper-1 /usr/libexec/polkit-agent-helper-1
/usr/lib/x86_64-linux-gnu/utempter/utempter /usr/libexec/utempter/utempter
/usr/lib/xorg/Xorg.wrap /usr/libexec/Xorg.wrap /usr/lib/snapd/snap-confine
/usr/lib/qemu/qemu-bridge-helper /usr/libexec/qemu-bridge-helper
/usr/lib/eject/dmcrypt-get-device
"

# Resultado del escaneo de find ("modo ruta" por línea); lo llena mod_run.
PRM_SCAN=""

_prm_scan_roots() {
    if [ -n "$PRM_SCAN_ROOTS" ]; then
        # shellcheck disable=SC2086 # lista separada por espacios a propósito
        printf '%s\n' $PRM_SCAN_ROOTS
        return
    fi
    _root_dev=$(stat -c %d /)
    printf '%s\n' /
    for _d in /usr /var /home /opt /srv; do
        [ -d "$_d" ] && [ "$(stat -c %d "$_d")" != "$_root_dev" ] && printf '%s\n' "$_d"
    done
}

# Un solo recorrido del disco para SUID/SGID y world-writable.
_prm_scan() {
    for _r in $(_prm_scan_roots); do
        find "$_r" -xdev -type f \( -perm -4000 -o -perm -2000 -o -perm -0002 \) \
            -exec stat -c '%a %n' {} + 2>/dev/null
    done | sort -u
}

# _prm_filter suid|ww -> rutas que cumplen el criterio
_prm_filter() {
    printf '%s\n' "$PRM_SCAN" | awk -v kind="$1" \
        -v wl="$(printf '%s %s' "$PRM_SUID_WHITELIST" "${PRM_SUID_EXTRA:-}" | tr '\n' ' ')" '
        BEGIN { n = split(wl, a, " "); for (i = 1; i <= n; i++) w[a[i]] = 1 }
        NF < 2 { next }
        {
            m = $1
            p = substr($0, length(m) + 2)
            s = (length(m) == 4) ? substr(m, 1, 1) + 0 : 0   # 4=SUID 2=SGID 1=sticky
            o = substr(m, length(m), 1) + 0                    # permisos de "otros"
            if (kind == "suid" && s >= 2 && !(p in w)) print p
            # En directorios temporales es normal (locks, sockets); se omiten.
            if (kind == "ww" && int(o / 2) % 2 == 1 && p !~ /^\/(tmp|var\/tmp|dev\/shm)\//) print p
        }'
}

# _prm_summarize LISTA -> "N a, b, c (+M más)"
_prm_summarize() {
    printf '%s\n' "$1" | awk -v max="$PRM_MAX_SHOW" '
        NF { c++; if (c <= max) l = l (c > 1 ? ", " : "") $0 }
        END { if (c > max) l = l " (+" c - max " más)"; print c + 0 " " l }'
}

# _prm_file ID RUTA MASCARA_PROHIBIDA "GRUPOS_VÁLIDOS" MODO_SUGERIDO GRUPO_SUGERIDO
_prm_file() {
    _id=$1 _f=$2 _mask=$3 _groups=$4 _mode_ok=$5 _grp_ok=$6
    _t="Permisos de $_f"
    if [ ! -e "$_f" ]; then
        emit "$_id" "$MOD_NAME" ALTA SKIP "$_t" "$_f no existe" "-"
        return
    fi
    read -r _mode _own _grp <<EOF
$(stat -c '%a %U %G' -- "$_f")
EOF
    _bad=""
    # shellcheck disable=SC2004 # $_mask conserva el 0 inicial (octal)
    [ $((0$_mode & $_mask)) -ne 0 ] && _bad="modo $_mode"
    [ "$_own" != root ] && _bad="${_bad:+$_bad, }propietario $_own"
    case " $_groups " in
        *" $_grp "*) ;;
        *) _bad="${_bad:+$_bad, }grupo $_grp" ;;
    esac

    if [ -n "$_bad" ]; then
        emit "$_id" "$MOD_NAME" ALTA FAIL "$_t" \
            "$_mode $_own:$_grp ($_bad). Usuarios sin privilegios podrían leer o modificar cuentas y hashes." \
            "chown root:$_grp_ok $_f && chmod $_mode_ok $_f"
    else
        emit "$_id" "$MOD_NAME" ALTA OK "$_t" "$_mode $_own:$_grp" "-"
    fi
}

# PRM-001..003: archivos de cuentas
_prm_account_files() {
    if [ "${DISTRO_FAMILY:-}" = debian ]; then
        _sh_mode=640 _sh_grp=shadow
    else
        _sh_mode=000 _sh_grp=root
    fi
    # passwd: nadie más que root escribe; shadow/gshadow: otros sin acceso y grupo sin escritura.
    _prm_file PRM-001 /etc/passwd 07022 "root" 644 root
    _prm_file PRM-002 /etc/shadow 07027 "root shadow" "$_sh_mode" "$_sh_grp"
    _prm_file PRM-003 /etc/gshadow 07027 "root shadow" "$_sh_mode" "$_sh_grp"
}

# PRM-004: binarios SUID/SGID fuera de la lista blanca
_prm_suid() {
    _t="Binarios SUID/SGID no esperados"
    _o=$(_prm_summarize "$(_prm_filter suid)")
    _n=${_o%% *}
    if [ "$_n" -gt 0 ]; then
        emit PRM-004 "$MOD_NAME" ALTA FAIL "$_t" \
            "$_n archivo(s): ${_o#* }. Un SUID desconocido puede usarse para escalar a root." \
            "Verificar a qué paquete pertenece ('rpm -qf' o 'dpkg -S'); si no es necesario: 'chmod u-s,g-s <archivo>'"
    else
        emit PRM-004 "$MOD_NAME" ALTA OK "$_t" "Todos los SUID/SGID están en la lista blanca" "-"
    fi
}

# PRM-005: archivos regulares escribibles por cualquier usuario
_prm_world_writable() {
    _t="Archivos escribibles por cualquier usuario"
    _o=$(_prm_summarize "$(_prm_filter ww)")
    _n=${_o%% *}
    if [ "$_n" -gt 0 ]; then
        emit PRM-005 "$MOD_NAME" MEDIA FAIL "$_t" \
            "$_n archivo(s): ${_o#* }. Cualquier usuario puede alterarlos (p. ej. inyectar código en scripts)." \
            "Quitar el permiso de escritura a otros: 'chmod o-w <archivo>'"
    else
        emit PRM-005 "$MOD_NAME" MEDIA OK "$_t" "No se encontraron archivos world-writable" "-"
    fi
}

# PRM-006: sticky bit en directorios temporales escribibles por todos
_prm_sticky() {
    _t="Sticky bit en directorios temporales"
    _bad=""
    _seen=""
    for _d in /tmp /var/tmp /dev/shm; do
        [ -d "$_d" ] || continue
        _m=$(stat -c %a "$_d")
        _seen="${_seen:+$_seen, }$_d ($_m)"
        if [ $((0$_m & 01000)) -eq 0 ] && [ $((0$_m & 02)) -ne 0 ]; then
            _bad="${_bad:+$_bad }$_d"
        fi
    done
    if [ -z "$_seen" ]; then
        emit PRM-006 "$MOD_NAME" ALTA SKIP "$_t" "No se encontraron directorios temporales" "-"
    elif [ -n "$_bad" ]; then
        emit PRM-006 "$MOD_NAME" ALTA FAIL "$_t" \
            "Sin sticky bit: $_bad. Cualquier usuario puede borrar o reemplazar archivos de otros." \
            "chmod 1777 $_bad"
    else
        emit PRM-006 "$MOD_NAME" ALTA OK "$_t" "$_seen" "-"
    fi
}

mod_run() {
    _prm_account_files
    log INFO "permisos: escaneando el sistema de archivos (puede tardar)"
    PRM_SCAN=$(_prm_scan)
    _prm_suid
    _prm_world_writable
    _prm_sticky
}