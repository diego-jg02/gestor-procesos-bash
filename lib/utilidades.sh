#!/usr/bin/env bash

es_entero_positivo() {
    [[ ${1-} =~ ^[1-9][0-9]*$ ]]
}

pid_valido() {
    local pid=${1-}
    es_entero_positivo "$pid" && ((${#pid} <= 10 && pid <= 2147483647))
}

pid_existe() {
    pid_valido "${1-}" || return 1
    # /proc también permite identificar un PID cuando kill -0 devuelve EPERM.
    kill -0 -- "$1" 2>/dev/null || [[ -d /proc/$1 ]]
}

cuenta_usuario() {
    local entrada=${1-} cuenta uid
    [[ -n $entrada && $entrada != -* && $entrada != *[[:space:][:cntrl:]:]* ]] || return 1
    IFS=: read -r cuenta _ uid _ < <(getent passwd "$entrada") || return 1
    [[ $cuenta == "$entrada" && $uid =~ ^[0-9]+$ ]] || return 1
    printf '%s\n' "$uid"
}

usuario_existe() {
    cuenta_usuario "${1-}" >/dev/null
}

estado_valido() {
    case ${1-} in Z|R|D) return 0 ;; *) return 1 ;; esac
}

porcentaje_valido() {
    [[ ${1-} =~ ^(([0-9]|[1-9][0-9])(\.[0-9]+)?|100(\.0+)?)$ ]]
}

intervalo_valido() {
    local intervalo=${1-}
    es_entero_positivo "$intervalo" && ((${#intervalo} <= 4 && intervalo <= 3600))
}

confirmar() {
    case ${1-} in [sS]|[sS][iIíÍ]) return 0 ;; *) return 1 ;; esac
}

error() {
    printf '%sError%s %s\n' "${COLOR_ERROR-}" "${COLOR_FIN-}" "$*" >&2
    return 1
}

aviso() {
    printf '%s%s%s\n' "${COLOR_AVISO-}" "$*" "${COLOR_FIN-}" >&2
}

hay_comando() {
    command -v "$1" >/dev/null 2>&1
}

validar_pid_consulta() {
    if ! pid_valido "${1-}"; then
        error 'El PID debe ser un entero positivo dentro del rango de Linux.'
    elif ! pid_existe "$1"; then
        error "El PID $1 no existe o no está visible para este usuario."
    fi
}

capturar_filas() {
    LC_ALL=C ps "$@" -o pid= -o ppid= -o user:32= -o state= -o pcpu= -o pmem= -o comm= -o args=
}

mostrar_encabezado_procesos() {
    printf '%7s %7s %-32s %1s %5s %5s %s\n' PID PPID USUARIO E %CPU %MEM 'NOMBRE COMANDO'
}

mostrar_filas() {
    if [[ -n $1 ]]; then
        mostrar_encabezado_procesos
        printf '%s\n' "$1"
    else
        printf 'No se encontraron procesos con ese criterio.\n'
    fi
}

registrar_accion() (
    local pid=${1-} accion=${2-} resultado=${3-} archivo directorio fecha operador
    archivo=${ASISTENTE_LOG_ARCHIVO:-${BASH_SOURCE[0]%/*}/../logs/acciones.log}
    directorio=$(dirname -- "$archivo") || return 1
    umask 077
    mkdir -p -- "$directorio" || return 1
    if [[ -L $archivo || ( -e $archivo && ! -f $archivo ) ]]; then
        error 'La ruta del registro debe ser un archivo regular sin enlace simbólico.'
        return 1
    fi
    fecha=$(date -Iseconds) || return 1
    operador=$(id -un) || return 1
    printf '%s\t%s\t%s\t%s\t%s\n' "$fecha" "$operador" \
        "${pid//[[:cntrl:]]/ }" "${accion//[[:cntrl:]]/ }" "${resultado//[[:cntrl:]]/ }" >> "$archivo"
)
