#!/usr/bin/env bash

auditar_red() {
    local pid=${1-} captura filas salida consultadas=0 visibles=0
    validar_pid_consulta "$pid" || return 1

    if hay_comando ss && captura=$(LC_ALL=C ss -tunap 2>/dev/null); then
        ((consultadas += 1))
        filas=$(awk -v pid="$pid" 'NR == 1 { cabecera=$0; next }
            $0 ~ (",pid=" pid "([,)]|$)") { if (!n++) print cabecera; print }' <<< "$captura") || return 1
        if [[ -n $filas ]]; then
            printf 'Conexiones y puertos (ss)\n%s\n' "$filas"
            ((visibles += 1))
        fi
    fi

    if hay_comando lsof; then
        # -a combina la selección por PID con la selección de sockets Internet.
        local estado=0
        salida=$(LC_ALL=C lsof -Pan -a -p "$pid" -i 2>/dev/null) || estado=$?
        if ((estado <= 1)); then
            ((consultadas += 1))
        fi
        if [[ $salida == *$'\n'* ]]; then
            printf 'Sockets Internet (lsof)\n%s\n' "$salida"
            ((visibles += 1))
        fi
    fi

    if ((visibles == 0)); then
        validar_pid_consulta "$pid" || return 1
        if ((consultadas == 0)); then
            error 'No se pudo consultar la red. Comprueba que ss (iproute2) o lsof esté disponible.'
            return 1
        fi
        printf 'No se encontraron conexiones ni puertos visibles para el PID %s.\n' "$pid"
        if [[ ! -r /proc/$pid/fd || ! -x /proc/$pid/fd ]]; then
            aviso 'Los permisos actuales pueden ocultar la asociación de sockets con el PID.'
        fi
    fi
}
