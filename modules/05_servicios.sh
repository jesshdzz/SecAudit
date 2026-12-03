# shellcheck shell=sh
# Módulo 5 — Servicios y paquetes. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: SRV-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="Servicios y paquetes"
MOD_NAME=servicios

SRV_TIMEOUT=180   # segundos máximos para consultar actualizaciones

# Servicios inseguros (texto plano o sin autenticación):
# id|severidad|nombre|unidades systemd|puertos proto/num|paquetes Fedora|paquetes Debian/Ubuntu
SRV_INSECURE="
SRV-002|ALTA|Telnet|telnet.socket telnetd.service|tcp/23|telnet-server|telnetd inetutils-telnetd
SRV-003|ALTA|rsh/rlogin/rexec|rsh.socket rlogin.socket rexec.socket|tcp/512 tcp/513 tcp/514|rsh-server|rsh-server rsh-redone-server
SRV-004|ALTA|FTP|vsftpd.service proftpd.service pure-ftpd.service|tcp/21|vsftpd proftpd|vsftpd proftpd-core pure-ftpd
SRV-005|MEDIA|TFTP|tftp.socket tftp.service tftpd-hpa.service|udp/69|tftp-server|tftpd-hpa tftpd
"

_srv_timeout() {
    if has_cmd timeout; then
        timeout "$SRV_TIMEOUT" "$@"
    else
        "$@"
    fi
}

# SRV-001: actualizaciones pendientes
_srv_updates() {
    _t="Actualizaciones pendientes"
    case ${PKG_MGR:-none} in
        dnf)
            # check-update: 0 = sin cambios, 100 = hay actualizaciones, otro = error.
            _out=$(_srv_timeout dnf -q check-update 2>/dev/null)
            _rc=$?
            case $_rc in
                0) _n=0 ;;
                100) _n=$(printf '%s\n' "$_out" | awk 'NF == 3 && $1 ~ /\./ { c++ } END { print c + 0 }') ;;
                *)
                    emit SRV-001 "$MOD_NAME" ALTA SKIP "$_t" "dnf check-update falló (código $_rc; ¿sin red?)" "-"
                    return
                    ;;
            esac
            _extra=""
            _sug="dnf upgrade --refresh"
            ;;
        apt-get)
            # Usa las listas locales: no ejecuta 'apt-get update' para no modificar el sistema.
            if ! _out=$(_srv_timeout apt-get -s upgrade 2>/dev/null); then
                emit SRV-001 "$MOD_NAME" ALTA SKIP "$_t" "apt-get -s upgrade falló" "-"
                return
            fi
            _n=$(printf '%s\n' "$_out" | grep -c '^Inst ')
            _sec=$(printf '%s\n' "$_out" | grep '^Inst ' | grep -ci 'security')
            _extra=" ($_sec de seguridad)"
            if [ -z "$(find /var/lib/apt/lists -maxdepth 1 -name '*_Packages*' -mtime -7 2>/dev/null | head -n 1)" ]; then
                _extra="$_extra. Las listas de paquetes tienen más de 7 días; el conteo puede estar incompleto"
            fi
            _sug="apt-get update && apt-get upgrade"
            ;;
        *)
            emit SRV-001 "$MOD_NAME" ALTA SKIP "$_t" "Gestor de paquetes no soportado" "-"
            return
            ;;
    esac

    if [ "$_n" -gt 0 ]; then
        emit SRV-001 "$MOD_NAME" ALTA FAIL "$_t" \
            "$_n paquete(s) sin actualizar$_extra. Pueden contener vulnerabilidades ya públicas." "$_sug"
    else
        emit SRV-001 "$MOD_NAME" ALTA OK "$_t" "Sistema al día$_extra" "-"
    fi
}

# SRV-002..005: servicios inseguros activos (por unidad systemd o por puerto en escucha)
_srv_insecure() {
    _listen=$(listening_sockets) || _listen=""
    if ! has_cmd systemctl && ! has_cmd ss; then
        _can_check=0
    else
        _can_check=1
    fi

    printf '%s\n' "$SRV_INSECURE" | while IFS='|' read -r _id _sev _name _units _ports _pk_fed _pk_deb; do
        [ -n "$_id" ] || continue
        _t="Servicio inseguro activo: $_name"
        if [ "$_can_check" = 0 ]; then
            emit "$_id" "$MOD_NAME" "$_sev" SKIP "$_t" "No hay systemctl ni ss para comprobarlo" "-"
            continue
        fi

        _active=""
        if has_cmd systemctl; then
            for _u in $_units; do
                systemctl is-active --quiet "$_u" 2>/dev/null && _active="${_active:+$_active }$_u"
            done
        fi
        _open=""
        for _p in $_ports; do
            _hit=$(printf '%s\n' "$_listen" | awk -F '\t' -v pr="${_p%/*}" -v po="${_p#*/}" '
                $1 == pr && $3 == po { print ($4 != "" ? $4 : "?"); exit }')
            [ -n "$_hit" ] && _open="${_open:+$_open, }$_p($_hit)"
        done

        if [ -z "$_active" ] && [ -z "$_open" ]; then
            emit "$_id" "$MOD_NAME" "$_sev" OK "$_t" "No hay servicio $_name activo" "-"
            continue
        fi

        if [ "${DISTRO_FAMILY:-}" = fedora ]; then
            _rm="dnf remove $_pk_fed"
        else
            _rm="apt-get purge $_pk_deb"
        fi
        if [ -n "$_active" ]; then
            _sug="systemctl disable --now $_active; si no se usa: $_rm"
        else
            _sug="Lo atiende otro proceso (p. ej. inetd/xinetd): deshabilitar su entrada y desinstalar con '$_rm'"
        fi
        emit "$_id" "$MOD_NAME" "$_sev" FAIL "$_t" \
            "Unidades: ${_active:-ninguna}; puertos: ${_open:-ninguno}. Transmite credenciales y datos sin cifrar." \
            "$_sug"
    done
}

mod_run() {
    _srv_updates
    _srv_insecure
}