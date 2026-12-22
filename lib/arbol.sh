#!/usr/bin/env bash

arbol_desde_ps() {
    local pid=$1 captura
    captura=$(LC_ALL=C ps -e -o pid= -o ppid= -o comm=) || return 1
    awk -v destino="$pid" '
        {
            pid=$1; ppid=$2; comando=$0
            sub(/^[[:space:]]*[0-9]+[[:space:]]+[0-9]+[[:space:]]+/, "", comando)
            padre[pid]=ppid; nombre[pid]=comando
            siguiente[pid]=primer_hijo[ppid]; primer_hijo[ppid]=pid
        }
        END {
            if (!(destino in padre)) exit 1
            pid=destino
            while (pid in padre && !ancestro_visto[pid]++) {
                ancestros[++n]=pid
                pid=padre[pid]
            }
            print "Ascendencia"
            for (i=n; i>=1; i--) {
                pid=ancestros[i]
                printf "PID=%d PPID=%d %s\n", pid, padre[pid], nombre[pid]
            }
            print "Descendencia"
            pendientes[++nodos]=destino; niveles[nodos]=0
            while (nodos > 0) {
                pid=pendientes[nodos]; nivel=niveles[nodos--]
                if (descendiente_visto[pid]++) continue
                printf "%*sPID=%d PPID=%d %s\n", nivel*2, "", pid, padre[pid], nombre[pid]
                for (hijo=primer_hijo[pid]; hijo!=""; hijo=siguiente[hijo]) {
                    pendientes[++nodos]=hijo; niveles[nodos]=nivel+1
                }
            }
        }
    ' <<< "$captura"
}

mostrar_arbol() {
    local pid=${1-} fila padres hijos
    validar_pid_consulta "$pid" || return 1
    fila=$(capturar_filas -p "$pid") || { error "El PID $pid dejó de estar visible."; return 1; }
    mostrar_filas "$fila"

    if hay_comando pstree && padres=$(pstree -aps "$pid" 2>/dev/null) \
        && hijos=$(pstree -p -l "$pid" 2>/dev/null) && [[ -n $padres && -n $hijos ]]; then
        printf '\nAscendencia\n%s\n\nDescendencia\n%s\n' "$padres" "$hijos"
    else
        arbol_desde_ps "$pid" || { error "No se pudo reconstruir el árbol del PID $pid."; return 1; }
    fi
}
