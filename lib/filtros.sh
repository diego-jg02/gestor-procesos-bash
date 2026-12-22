#!/usr/bin/env bash

filtrar_por_usuario() {
    local usuario=${1-} uid filas estado=0
    uid=$(cuenta_usuario "$usuario") || { error 'Escribe el nombre de una cuenta existente.'; return 1; }
    filas=$(capturar_filas -u "$uid") || estado=$?
    if ((estado > 1)); then
        error "No se pudo consultar los procesos de $usuario."
        return 1
    fi
    mostrar_filas "$filas"
}

filtrar_por_estado() {
    local estado=${1-} captura filas
    estado_valido "$estado" || { error 'Estado inválido. Usa Z (zombi), R (ejecutable) o D (espera no interrumpible).'; return 1; }
    captura=$(capturar_filas -e) || { error 'No se pudo obtener la lista de procesos.'; return 1; }
    filas=$(awk -v estado="$estado" '$4 == estado' <<< "$captura") || return 1
    mostrar_filas "$filas"
}

filtrar_por_consumo() {
    local campo=${1-} limite=${2-} columna captura orden filas
    case $campo in
        cpu) columna=5 ;;
        mem) columna=6 ;;
        *) error 'El campo de consumo debe ser cpu o mem.'; return 1 ;;
    esac
    if ! es_entero_positivo "$limite" || ((${#limite} > 4 || limite > 1000)); then
        error 'La cantidad de filas debe estar entre 1 y 1000.'
        return 1
    fi
    captura=$(capturar_filas -e) || { error 'No se pudo obtener la lista de procesos.'; return 1; }
    orden=$(LC_ALL=C sort -k"$columna,$columna"nr -k1,1n <<< "$captura") || return 1
    filas=$(head -n "$limite" <<< "$orden") || return 1
    mostrar_filas "$filas"
}
