# shellcheck shell=sh
# Módulo 6 — Logs y accesos. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: LOG-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="Logs y accesos"
MOD_NAME=logs

LOG_SINCE_DAYS=7
LOG_FAIL_THRESHOLD=20      # fallos de login en la ventana que se consideran fuerza bruta
LOG_INPUT_FILE=${LOG_INPUT_FILE:-}   # para pruebas: archivo con líneas de log

# Lo llena mod_run: líneas de autenticación y descripción de su origen.
LOG_LINES=""
LOG_SRC=""

# Lee auth/authpriv (sshd, sudo, su, login, PAM) de journald; si no hay journal,
# usa AUTH_LOG (/var/log/secure o /var/log/auth.log) sin filtro de fecha.
_log_load() {
    if [ -n "$LOG_INPUT_FILE" ]; then
        LOG_LINES=$(cat "$LOG_INPUT_FILE") && LOG_SRC="$LOG_INPUT_FILE"
        return
    fi
    if has_cmd journalctl; then
        LOG_LINES=$(journalctl -q --no-pager -o short --since "$LOG_SINCE_DAYS days ago" \
            SYSLOG_FACILITY=4 SYSLOG_FACILITY=10 2>/dev/null)
        if [ -n "$LOG_LINES" ]; then
            LOG_SRC="journald, últimos $LOG_SINCE_DAYS días"
            return
        fi
    fi
    if [ "${AUTH_LOG:-journal}" != journal ] && [ -r "$AUTH_LOG" ]; then
        LOG_LINES=$(cat "$AUTH_LOG")
        LOG_SRC="$AUTH_LOG"
    fi
}

# LOG-001: intentos de autenticación fallidos
_log_failed_logins() {
    _t="Intentos de inicio de sesión fallidos"
    if [ -z "$LOG_SRC" ]; then
        emit LOG-001 "$MOD_NAME" MEDIA SKIP "$_t" "No hay registros de autenticación (journal vacío y sin archivo de log)" "-"
        return
    fi
    # SSH se cuenta por "Failed ..."; los fallos locales (su, sudo, login) por pam_unix,
    # excluyendo las líneas de sshd para no contar dos veces el mismo intento.
    _o=$(printf '%s\n' "$LOG_LINES" | awk '
        /Failed (password|publickey|keyboard-interactive)/ {
            n++; ssh++
            if (match($0, /from [0-9a-fA-F.:]+ port/)) ips[substr($0, RSTART + 5, RLENGTH - 10)]++
            next
        }
        /authentication failure/ && !/sshd/ { n++; loc++ }
        END {
            for (k = 0; k < 3; k++) {
                best = ""; max = 0
                for (ip in ips) if (ips[ip] > max) { max = ips[ip]; best = ip }
                if (best == "") break
                top = top (k ? ", " : "") best "(" max ")"
                delete ips[best]
            }
            printf "%d %d %d %s\n", n, ssh, loc, (top == "" ? "-" : top)
        }')
    read -r _n _ssh _loc _top <<EOF
$_o
EOF
    _det="$_n fallos ($LOG_SRC): $_ssh por SSH, $_loc locales; IPs con más intentos: $_top"
    if [ "$_n" -ge "$LOG_FAIL_THRESHOLD" ]; then
        emit LOG-001 "$MOD_NAME" MEDIA FAIL "$_t" \
            "$_det. Un volumen alto indica intentos de fuerza bruta." \
            "Instalar fail2ban para bloquear IPs reincidentes y usar 'PasswordAuthentication no' en SSH"
    else
        emit LOG-001 "$MOD_NAME" MEDIA OK "$_t" "$_det" "-"
    fi
}

# LOG-002: uso de sudo y intentos rechazados
_log_sudo() {
    _t="Uso de sudo e intentos rechazados"
    if [ -z "$LOG_SRC" ]; then
        emit LOG-002 "$MOD_NAME" MEDIA SKIP "$_t" "No hay registros de autenticación (journal vacío y sin archivo de log)" "-"
        return
    fi
    # Formato: "... sudo[PID]:   usuario : TTY=... ; USER=root ; COMMAND=..."
    # Salida separada por ";" (los nombres de usuario no llevan ";").
    _o=$(printf '%s\n' "$LOG_LINES" | awk '
        / sudo\[[0-9]+\]: / {
            s = $0
            sub(/^.* sudo\[[0-9]+\]: +/, "", s)
            u = s
            sub(/ :.*/, "", u)
            if (s ~ /incorrect password attempt|NOT in sudoers|NOT allowed/) { f++; fu[u]++ }
            else if (s ~ /COMMAND=/) { n++; nu[u]++ }
        }
        END {
            for (k in nu) lu = lu (lu == "" ? "" : ",") k "(" nu[k] ")"
            for (k in fu) lf = lf (lf == "" ? "" : ",") k "(" fu[k] ")"
            printf "%d;%d;%s;%s\n", n, f, (lu == "" ? "-" : lu), (lf == "" ? "-" : lf)
        }')
    IFS=';' read -r _n _f _users _fusers <<EOF
$_o
EOF
    if [ "$_f" -gt 0 ]; then
        emit LOG-002 "$MOD_NAME" MEDIA WARN "$_t" \
            "$_f intento(s) rechazado(s) por: $_fusers; $_n comando(s) por: $_users ($LOG_SRC). Puede indicar una cuenta comprometida intentando escalar." \
            "Revisar con 'journalctl SYSLOG_IDENTIFIER=sudo' y, si no fue el usuario, cambiar su contraseña y retirarlo del grupo ${SUDO_GROUP:-sudo}"
    else
        emit LOG-002 "$MOD_NAME" MEDIA OK "$_t" "$_n comando(s) por: $_users; sin intentos rechazados ($LOG_SRC)" "-"
    fi
}

# LOG-003: auditd instalado y activo
_log_auditd() {
    _t="Servicio de auditoría (auditd)"
    if [ "${DISTRO_FAMILY:-}" = fedora ]; then
        _sug="dnf install audit && systemctl enable --now auditd"
    else
        _sug="apt-get install auditd && systemctl enable --now auditd"
    fi
    if ! has_cmd systemctl; then
        emit LOG-003 "$MOD_NAME" BAJA SKIP "$_t" "systemctl no disponible" "-"
    elif systemctl is-active --quiet auditd 2>/dev/null; then
        emit LOG-003 "$MOD_NAME" BAJA OK "$_t" "auditd activo" "-"
    elif has_cmd auditd; then
        emit LOG-003 "$MOD_NAME" BAJA FAIL "$_t" \
            "auditd instalado pero inactivo. Sin auditoría no queda rastro de cambios a archivos críticos ni de uso de privilegios." \
            "systemctl enable --now auditd"
    else
        emit LOG-003 "$MOD_NAME" BAJA FAIL "$_t" \
            "auditd no está instalado. Sin auditoría no queda rastro de cambios a archivos críticos ni de uso de privilegios." \
            "$_sug"
    fi
}

mod_run() {
    _log_load
    _log_failed_logins
    _log_sudo
    _log_auditd
}