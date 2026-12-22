#!/usr/bin/env bash

filtrar_archivos_lsof() {
    LC_ALL=C awk -v pid="$1" '
        function permiso_denegado(linea) {
            return tolower(linea) ~ /permission denied|operation not permitted/
        }
        $1 == "COMMAND" {
            for (i=1; i<=NF; i++) {
                if ($i == "PID") columna_pid=i
                if ($i == "FD") columna_fd=i
                if ($i == "TYPE") columna_tipo=i
            }
            cabecera=$0
            next
        }
        /^lsof:/ { if (permiso_denegado($0)) parcial=1; next }
        columna_pid && columna_fd && columna_tipo && $columna_pid == pid {
            if (toupper($columna_fd) == "NOFD" || toupper($columna_tipo) == "UNKNOWN" ||
                (permiso_denegado($0) && $0 ~ /[(][^)]*[)]$/)) {
                parcial=1
                next
            }
            filas[++n]=$0
        }
        END {
            print parcial+0
            if (n) print cabecera
            for (i=1; i<=n; i++) print filas[i]
        }
    '
}

archivos_desde_proc() {
    local pid=$1 parcial=$2 directorio enlace destino cantidad=0 ilegibles=0
    directorio=/proc/$pid/fd
    if [[ ! -r $directorio || ! -x $directorio ]]; then
        error "Acceso denegado a $directorio con los permisos actuales."
        return 1
    fi

    for enlace in "$directorio"/[0-9]*; do
        [[ -L $enlace ]] || continue
        if destino=$(readlink -- "$enlace" 2>/dev/null); then
            printf '%s -> %s\n' "${enlace##*/}" "${destino//[[:cntrl:]]/?}"
            ((cantidad += 1))
        else
            ((ilegibles += 1))
        fi
    done

    validar_pid_consulta "$pid" || return 1
    if ((cantidad == 0 && (ilegibles > 0 || parcial))); then
        error "No se pudo acceder a los descriptores del PID $pid. Comprueba los permisos y vuelve a intentarlo."
        return 1
    fi
    if ((ilegibles > 0 || parcial)); then
        aviso 'Vista de archivos con acceso parcial. Se muestran los descriptores que pudieron leerse.'
    elif ((cantidad == 0)); then
        printf 'No hay descriptores abiertos visibles para el PID %s.\n' "$pid"
    fi
}

mostrar_archivos() {
    local pid=${1-} salida filas parcial=0
    validar_pid_consulta "$pid" || return 1

    if hay_comando lsof; then
        salida=$(LC_ALL=C lsof -nP -p "$pid" 2>&1) || :
        filas=$(filtrar_archivos_lsof "$pid" <<< "$salida") || return 1
        parcial=${filas%%$'\n'*}
        if [[ $filas == *$'\n'* ]]; then
            printf '%s\n' "${filas#*$'\n'}"
            if ((parcial)); then
                aviso 'Vista de archivos con acceso parcial. Algunos archivos o descriptores quedaron inaccesibles.'
            fi
            return 0
        fi
    fi

    validar_pid_consulta "$pid" || return 1
    archivos_desde_proc "$pid" "$parcial"
}
