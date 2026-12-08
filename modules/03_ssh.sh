# shellcheck shell=sh
# Módulo 3 — SSH. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: SSH-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="SSH"
MOD_NAME=ssh

SSH_CONFIG=${SSH_CONFIG:-/etc/ssh/sshd_config}
SSH_DROPIN=/etc/ssh/sshd_config.d/00-secaudit.conf
SSH_MAX_AUTH_TRIES=4

# Lo llena _ssh_load: líneas "clave valor" en minúsculas, como las da 'sshd -T'.
SSH_CFG=""
SSH_SRC=""

# Concatena sshd_config con sus Include (un nivel) en el orden en que aparecen.
_ssh_expand() {
    while IFS= read -r _line || [ -n "$_line" ]; do
        case $_line in
            [Ii]nclude[[:space:]]*)
                for _pat in ${_line#*[[:space:]]}; do
                    case $_pat in /*) ;; *) _pat=/etc/ssh/$_pat ;; esac
                    # shellcheck disable=SC2086 # el patrón se expande a propósito
                    for _inc in $_pat; do
                        [ -r "$_inc" ] && cat "$_inc"
                    done
                done
                ;;
            *) printf '%s\n' "$_line" ;;
        esac
    done <"$1"
}

# Lectura directa cuando 'sshd -T' falla (p. ej. sin llaves de host o sin /run/sshd).
# Gana el primer valor de cada clave y se ignoran los bloques Match.
_ssh_parse() {
    _ssh_expand "$1" | awk '
        { sub(/#.*/, "") }
        NF == 0 { next }
        tolower($1) == "match" { exit }
        {
            k = tolower($1)
            if (k in seen) next
            seen[k] = 1
            $1 = ""
            sub(/^[ \t=]+/, "")
            print k " " tolower($0)
        }'
}

_ssh_load() {
    has_cmd sshd || return 1
    if SSH_CFG=$(sshd -T 2>/dev/null) && [ -n "$SSH_CFG" ]; then
        SSH_SRC="sshd -T"
    elif [ -r "$SSH_CONFIG" ]; then
        SSH_CFG=$(_ssh_parse "$SSH_CONFIG")
        SSH_SRC="$SSH_CONFIG"
    else
        return 1
    fi
}

# _ssh_get CLAVE DEFECTO -> valor efectivo (el defecto de OpenSSH si no está definido)
_ssh_get() {
    _v=$(printf '%s\n' "$SSH_CFG" | awk -v k="$1" '$1 == k { print $2; exit }')
    printf '%s' "${_v:-$2}"
}

_ssh_sug() {
    if [ "${DISTRO_FAMILY:-}" = fedora ]; then _svc=sshd; else _svc=ssh; fi
    printf "Poner '%s' en %s y aplicar con 'sshd -t && systemctl reload %s'" "$1" "$SSH_DROPIN" "$_svc"
}

# _ssh_emit ID SEVERIDAD ESTADO TITULO PARAMETRO VALOR RIESGO VALOR_SEGURO
_ssh_emit() {
    if [ "$3" = OK ]; then
        emit "$1" "$MOD_NAME" "$2" OK "$4" "$5 $6 ($SSH_SRC)" "-"
    else
        emit "$1" "$MOD_NAME" "$2" "$3" "$4" "$5 $6 ($SSH_SRC). $7" "$(_ssh_sug "$5 $8")"
    fi
}

_ssh_root_login() {
    _v=$(_ssh_get permitrootlogin prohibit-password)
    case $_v in
        no) _st=OK ;;
        yes) _st=FAIL ;;
        *) _st=WARN ;;   # prohibit-password / without-password / forced-commands-only
    esac
    _ssh_emit SSH-001 CRITICA "$_st" "Login de root por SSH" PermitRootLogin "$_v" \
        "Root es el usuario más atacado; se debe entrar con un usuario normal y elevar con sudo." no
}

_ssh_password_auth() {
    _v=$(_ssh_get passwordauthentication yes)
    if [ "$_v" = no ]; then _st=OK; else _st=FAIL; fi
    _ssh_emit SSH-002 MEDIA "$_st" "Autenticación por contraseña en SSH" PasswordAuthentication "$_v" \
        "Permite ataques de fuerza bruta; usar llaves (ssh-copy-id) antes de deshabilitarla." no
}

_ssh_empty_pw() {
    _v=$(_ssh_get permitemptypasswords no)
    if [ "$_v" = no ]; then _st=OK; else _st=FAIL; fi
    _ssh_emit SSH-003 CRITICA "$_st" "Contraseñas vacías en SSH" PermitEmptyPasswords "$_v" \
        "Una cuenta sin contraseña queda abierta a cualquiera desde la red." no
}

_ssh_max_tries() {
    _v=$(_ssh_get maxauthtries 6)
    case $_v in '' | *[!0-9]*) _v=6 ;; esac
    if [ "$_v" -le "$SSH_MAX_AUTH_TRIES" ]; then _st=OK; else _st=FAIL; fi
    _ssh_emit SSH-004 BAJA "$_st" "Intentos de autenticación por conexión" MaxAuthTries "$_v" \
        "Más intentos por conexión aceleran la fuerza bruta." "$SSH_MAX_AUTH_TRIES"
}

_ssh_x11() {
    _v=$(_ssh_get x11forwarding no)
    if [ "$_v" = no ]; then _st=OK; else _st=FAIL; fi
    _ssh_emit SSH-005 BAJA "$_st" "Reenvío X11 en SSH" X11Forwarding "$_v" \
        "Expone el servidor gráfico del cliente al servidor remoto." no
}

mod_run() {
    if ! _ssh_load; then
        for _c in "SSH-001 CRITICA Login de root por SSH" "SSH-002 MEDIA Autenticación por contraseña en SSH" \
            "SSH-003 CRITICA Contraseñas vacías en SSH" "SSH-004 BAJA Intentos de autenticación por conexión" \
            "SSH-005 BAJA Reenvío X11 en SSH"; do
            # shellcheck disable=SC2086 # id y severidad sin espacios; el resto es el título
            set -- $_c
            _id=$1 _sev=$2
            shift 2
            emit "$_id" "$MOD_NAME" "$_sev" SKIP "$*" "Servidor OpenSSH no instalado; no aplica" "-"
        done
        return
    fi
    _ssh_root_login
    _ssh_password_auth
    _ssh_empty_pw
    _ssh_max_tries
    _ssh_x11
}