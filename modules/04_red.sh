# shellcheck shell=sh
# Módulo 4 — Red y firewall. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: RED-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="Red y firewall"
MOD_NAME=red

RED_SYSCTL_FILE=/etc/sysctl.d/60-secaudit.conf

# RED-001: servicios escuchando en interfaces distintas de loopback
_red_listen() {
    _t="Servicios expuestos a la red"
    if ! _l=$(listening_sockets); then
        emit RED-001 "$MOD_NAME" MEDIA SKIP "$_t" "ss no está disponible (paquete iproute2)" "-"
        return
    fi
    # Agrupa IPv4/IPv6 del mismo servicio: "tcp/22(sshd)".
    _o=$(printf '%s\n' "$_l" | awk -F '\t' '
        NF && !($2 ~ /^127\./ || $2 == "[::1]" || $2 == "::1" || $2 ~ /%lo$/) {
            k = $1 "/" $3 ($4 != "" ? "(" $4 ")" : "")
            if (!(k in seen)) { seen[k] = 1; l = l (c++ ? ", " : "") k }
        }
        END { print c + 0 " " l }')
    _n=${_o%% *}
    if [ "$_n" -gt 0 ]; then
        emit RED-001 "$MOD_NAME" MEDIA WARN "$_t" \
            "$_n puerto(s): ${_o#* }. Cada servicio expuesto amplía la superficie de ataque." \
            "Deshabilitar lo innecesario con 'systemctl disable --now <servicio>' o restringirlo con el firewall"
    else
        emit RED-001 "$MOD_NAME" MEDIA OK "$_t" "Solo hay servicios escuchando en loopback" "-"
    fi
}

# RED-002: firewall activo (firewalld, ufw o una cadena input de nftables)
_red_firewall() {
    _t="Firewall activo"
    if [ "${DISTRO_FAMILY:-}" = fedora ]; then
        _sug="systemctl enable --now firewalld"
    else
        _sug="apt-get install ufw && ufw allow ssh && ufw default deny incoming && ufw enable"
    fi

    if has_cmd systemctl && systemctl is-active --quiet firewalld 2>/dev/null; then
        _zone=$(firewall-cmd --get-default-zone 2>/dev/null)
        emit RED-002 "$MOD_NAME" ALTA OK "$_t" "firewalld activo (zona por defecto: ${_zone:-?})" "-"
    elif has_cmd ufw && ufw status 2>/dev/null | grep -q '^Status: active'; then
        emit RED-002 "$MOD_NAME" ALTA OK "$_t" "ufw activo" "-"
    elif has_cmd nft && _rules=$(nft list ruleset 2>/dev/null) &&
        printf '%s\n' "$_rules" | grep -q 'hook input'; then
        if printf '%s\n' "$_rules" | grep 'hook input' | grep -q 'policy drop'; then
            emit RED-002 "$MOD_NAME" ALTA OK "$_t" "nftables con cadena input y política drop" "-"
        else
            emit RED-002 "$MOD_NAME" ALTA WARN "$_t" \
                "Hay reglas nftables de entrada pero la política es accept: lo no filtrado explícitamente pasa." \
                "$_sug"
        fi
    else
        emit RED-002 "$MOD_NAME" ALTA FAIL "$_t" \
            "No hay firewall activo (detectado: ${FIREWALL:-none}). Todo puerto abierto queda accesible desde la red." \
            "$_sug"
    fi
}

# RED-003: reenvío de paquetes (el equipo actúa como router)
_red_forward() {
    _t="Reenvío de paquetes IP (ip_forward)"
    _bad=""
    _found=0
    for _k in net.ipv4.ip_forward net.ipv6.conf.all.forwarding; do
        _v=$(read_sysctl "$_k") || continue
        _found=1
        [ "$_v" = 1 ] && _bad="${_bad:+$_bad, }$_k=1"
    done
    if [ "$_found" = 0 ]; then
        emit RED-003 "$MOD_NAME" MEDIA SKIP "$_t" "No se pudo leer /proc/sys/net" "-"
    elif [ -n "$_bad" ]; then
        emit RED-003 "$MOD_NAME" MEDIA WARN "$_t" \
            "$_bad. Solo es necesario en routers o hosts de contenedores/VMs; si no, permite enrutar tráfico ajeno." \
            "Si no se necesita, agregar '<parámetro> = 0' a $RED_SYSCTL_FILE y aplicar con 'sysctl --system'"
    else
        emit RED-003 "$MOD_NAME" MEDIA OK "$_t" "Reenvío deshabilitado" "-"
    fi
}

# RED-004: aceptación de ICMP redirects
_red_redirects() {
    _t="Aceptación de ICMP redirects"
    _bad=""
    _found=0
    for _k in net.ipv4.conf.all.accept_redirects net.ipv4.conf.default.accept_redirects \
        net.ipv6.conf.all.accept_redirects net.ipv6.conf.default.accept_redirects; do
        _v=$(read_sysctl "$_k") || continue
        _found=1
        [ "$_v" != 0 ] && _bad="${_bad:+$_bad, }$_k=$_v"
    done
    if [ "$_found" = 0 ]; then
        emit RED-004 "$MOD_NAME" MEDIA SKIP "$_t" "No se pudo leer /proc/sys/net" "-"
    elif [ -n "$_bad" ]; then
        emit RED-004 "$MOD_NAME" MEDIA FAIL "$_t" \
            "$_bad. Un atacante en la red local puede desviar el tráfico con redirects falsos." \
            "Agregar '<parámetro> = 0' por cada uno a $RED_SYSCTL_FILE y aplicar con 'sysctl --system'"
    else
        emit RED-004 "$MOD_NAME" MEDIA OK "$_t" "ICMP redirects rechazados" "-"
    fi
}

mod_run() {
    _red_listen
    _red_firewall
    _red_forward
    _red_redirects
}