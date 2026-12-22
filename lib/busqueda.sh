#!/usr/bin/env bash

nombre_valido() {
    [[ -n ${1-} && ${#1} -le 255 && $1 != *[[:cntrl:]]* ]]
}

alias_ejecutable() {
    local pid=$1 ruta ruta_real
    { IFS= read -r -d '' ruta < "/proc/$pid/cmdline"; } 2>/dev/null || return 1
    case $ruta in
        /*) ruta_real=/proc/$pid/root$ruta ;;
        */*) ruta_real=/proc/$pid/cwd/$ruta ;;
        *) return 1 ;;
    esac
    # Un argv[0] editable solo cuenta como alias si llega al mismo archivo.
    [[ $ruta_real -ef /proc/$pid/exe ]] || return 1
    printf '%s\n' "${ruta##*/}"
}

buscar_proceso() {
    local modo=$1 texto=$2 captura fila pid nombre binario alias filas=
    captura=$(capturar_filas -e) || { error 'No se pudo obtener la lista de procesos.'; return 1; }
    while IFS= read -r fila; do
        read -r pid _ <<< "$fila"
        pid_valido "$pid" || continue
        case $modo in
            parcial)
                { IFS= read -r nombre < "/proc/$pid/comm"; } 2>/dev/null || nombre=
                if [[ $nombre != *"$texto"* ]]; then
                    alias=$(alias_ejecutable "$pid") || alias=
                    [[ $alias == *"$texto"* ]] || continue
                fi
                ;;
            exacto)
                binario=$(readlink -- "/proc/$pid/exe" 2>/dev/null) || binario=
                binario=${binario%' (deleted)'}
                if [[ ${binario##*/} != "$texto" ]]; then
                    alias=$(alias_ejecutable "$pid") || alias=
                    [[ $alias == "$texto" ]] || continue
                fi
                ;;
        esac
        filas+=$fila$'\n'
    done <<< "$captura"
    mostrar_filas "${filas%$'\n'}"
}

buscar_parcial() {
    nombre_valido "${1-}" || { error 'Escribe entre 1 y 255 caracteres de texto.'; return 1; }
    buscar_proceso parcial "$1"
}

buscar_exacto() {
    if ! nombre_valido "${1-}" || [[ $1 == */* ]]; then
        error 'Escribe solo el nombre exacto del binario, sin ruta.'
        return 1
    fi
    buscar_proceso exacto "$1"
}
