# shellcheck shell=sh
# Módulo 7 — Kernel y MAC. Lo carga auditor.sh; no se ejecuta directo.
# Prefijo de ids: KRN-NNN

# shellcheck disable=SC2034 # lo lee auditor.sh --list
MOD_TITLE="Kernel y MAC"
MOD_NAME=kernel

KRN_SYSCTL_FILE=/etc/sysctl.d/60-secaudit.conf
KRN_SYSFS=${KRN_SYSFS:-/sys}   # sobreescribible para pruebas

# _krn_sysctl ID SEVERIDAD TITULO CLAVE MINIMO RIESGO
# FAIL si el valor es menor que MINIMO.
_krn_sysctl() {
    _v=$(read_sysctl "$4")
    case $_v in
        '' | *[!0-9]*)
            emit "$1" "$MOD_NAME" "$2" SKIP "$3" "No se pudo leer $4" "-"
            ;;
        *)
            if [ "$_v" -ge "$5" ]; then
                emit "$1" "$MOD_NAME" "$2" OK "$3" "$4=$_v" "-"
            else
                emit "$1" "$MOD_NAME" "$2" FAIL "$3" "$4=$_v (se espera >= $5). $6" \
                    "Agregar '$4 = $5' a $KRN_SYSCTL_FILE y aplicar con 'sysctl --system'"
            fi
            ;;
    esac
}

# KRN-004: SELinux (Fedora) o AppArmor (Ubuntu/Debian) en modo de aplicación
_krn_mac() {
    _t="Control de acceso obligatorio (SELinux/AppArmor)"
    _se=$KRN_SYSFS/fs/selinux/enforce
    _aa_on=$KRN_SYSFS/module/apparmor/parameters/enabled
    _aa_prof=$KRN_SYSFS/kernel/security/apparmor/profiles

    if [ -r "$_se" ]; then
        if [ "$(cat "$_se")" = 1 ]; then
            emit KRN-004 "$MOD_NAME" ALTA OK "$_t" "SELinux en modo enforcing" "-"
        else
            emit KRN-004 "$MOD_NAME" ALTA WARN "$_t" \
                "SELinux en modo permissive: registra violaciones pero no las bloquea." \
                "setenforce 1 y poner 'SELINUX=enforcing' en /etc/selinux/config"
        fi
    elif [ -r "$_aa_on" ] && [ "$(cat "$_aa_on")" = Y ]; then
        _enf=0 _cmp=0
        if [ -r "$_aa_prof" ]; then
            _enf=$(grep -c '(enforce)$' "$_aa_prof")
            _cmp=$(grep -c '(complain)$' "$_aa_prof")
        fi
        if [ "$_enf" -gt 0 ]; then
            emit KRN-004 "$MOD_NAME" ALTA OK "$_t" "AppArmor activo: $_enf perfiles en enforce, $_cmp en complain" "-"
        else
            emit KRN-004 "$MOD_NAME" ALTA WARN "$_t" \
                "AppArmor activo pero sin perfiles en enforce ($_cmp en complain): no restringe ningún proceso." \
                "apt-get install apparmor-profiles && aa-enforce /etc/apparmor.d/*"
        fi
    else
        if [ "${DISTRO_FAMILY:-}" = fedora ]; then
            _sug="Poner 'SELINUX=enforcing' en /etc/selinux/config, ejecutar 'fixfiles onboot' y reiniciar"
        else
            _sug="apt-get install apparmor apparmor-utils && systemctl enable --now apparmor (requiere reiniciar)"
        fi
        emit KRN-004 "$MOD_NAME" ALTA FAIL "$_t" \
            "Ni SELinux ni AppArmor están activos. Un servicio comprometido tiene todos los permisos de su usuario." \
            "$_sug"
    fi
}

mod_run() {
    _krn_sysctl KRN-001 ALTA "Aleatorización del espacio de direcciones (ASLR)" kernel.randomize_va_space 2 \
        "Sin ASLR completo las direcciones de memoria son predecibles y los exploits son más fáciles."
    _krn_sysctl KRN-002 MEDIA "Ocultar direcciones del kernel (kptr_restrict)" kernel.kptr_restrict 1 \
        "Usuarios sin privilegios ven direcciones del kernel que facilitan ataques."
    _krn_sysctl KRN-003 BAJA "Restringir dmesg a root (dmesg_restrict)" kernel.dmesg_restrict 1 \
        "Cualquier usuario puede leer el log del kernel, que puede revelar direcciones y hardware."
    _krn_mac
}