#!/usr/bin/env bash

capturar_pid() {
    local pid=${1-} fila
    validar_pid_consulta "$pid" || return 1
    fila=$(capturar_filas -p "$pid") || { error "El PID $pid dejó de estar visible."; return 1; }
    mostrar_filas "$fila"
}

capturar_usuario() {
    filtrar_por_usuario "${1-}"
}

monitorear() (
    local captura=$1 valor=$2 intervalo=$3 interrumpido=0
    intervalo_valido "$intervalo" || { error 'El intervalo debe estar entre 1 y 3600 segundos.'; return 1; }
    trap 'interrumpido=1' INT
    while ((!interrumpido)); do
        if [[ -t 0 && -t 1 && -n ${TERM-} && $TERM != dumb ]] && hay_comando clear; then
            clear 2>/dev/null || :
        fi
        printf 'Monitor en tiempo real · %s · Ctrl+C para volver\n\n' "$(date '+%F %T')"
        if ! "$captura" "$valor" && ((!interrumpido)); then
            return 1
        fi
        if ((!interrumpido)); then
            sleep "$intervalo" || ((interrumpido)) || return 1
        fi
    done
    printf '\nMonitor detenido.\n'
)

monitor_pid() {
    monitorear capturar_pid "${1-}" "${2-}"
}

monitor_usuario() {
    monitorear capturar_usuario "${1-}" "${2-}"
}
