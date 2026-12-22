#!/usr/bin/env bash

if [ -z "${BASH_VERSION-}" ]; then
    printf 'Este programa requiere Bash 5 o superior.\n' >&2
    exit 1
fi

RAIZ_ASISTENTE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1

cargar_modulos() {
    local modulo
    # shellcheck source=config/colores.sh
    source "$RAIZ_ASISTENTE/config/colores.sh" || return 1
    for modulo in utilidades filtros busqueda arbol archivos red control monitor; do
        # shellcheck disable=SC1090,SC1091
        source "$RAIZ_ASISTENTE/lib/$modulo.sh" || return 1
    done
    configurar_colores
}

mostrar_identidad() {
    printf '%sAsistente de Control y Auditoría de Procesos%s\n' "${COLOR_TITULO-}" "${COLOR_FIN-}"
    printf 'Integrantes · Melany González y Diego González\n\n'
}

mostrar_ayuda() {
    mostrar_identidad
    cat <<'AYUDA'
Uso: bash asistente.sh [--help]

1. Filtros por usuario, estado Z/R/D o mayor consumo de CPU/memoria.
2. Búsqueda literal por nombre o exacta por nombre de binario.
3. Árbol de ascendencia y descendencia de un PID.
4. Archivos y descriptores abiertos por un PID.
5. Conexiones y puertos TCP/UDP visibles para un PID.
6. Control con confirmación: prioridad, pausa, reanudación y finalización.
7. Monitor por PID o usuario. Pulsa Ctrl+C para volver al menú.
8. Ayuda y créditos.
0. Salir.

Escribe s o sí para confirmar una acción. El cierre forzado pide otra
confirmación tras agotarse la espera de SIGTERM. NO_COLOR desactiva el color.
AYUDA
}

comprobar_entorno() {
    local herramienta
    if [[ $OSTYPE != linux* || ! -r /proc/self/stat ]]; then
        error 'Ejecuta el asistente en Kali Linux con /proc accesible.'
        return 1
    fi
    for herramienta in ps getent awk sort head sleep readlink renice date id dirname mkdir; do
        if ! hay_comando "$herramienta"; then
            error "Falta la dependencia obligatoria $herramienta. Consulta el README."
            return 1
        fi
    done
    if ! hay_comando pstree; then aviso 'pstree no está disponible. Se usará el árbol de ps.'; fi
    if ! hay_comando lsof; then aviso 'lsof no está disponible. Se usará /proc para los archivos.'; fi
    if ! hay_comando ss && ! hay_comando lsof; then aviso 'La auditoría de red requiere ss o lsof.'; fi
}

solicitar() {
    printf '%s' "$2"
    IFS= read -r "$1"
}

menu_filtros() {
    local opcion entrada campo limite
    printf '\n1. Usuario\n2. Estado\n3. Consumo\n0. Volver\n'
    solicitar opcion 'Tipo de filtro: ' || return 1
    case $opcion in
        1) solicitar entrada 'Nombre del usuario: ' && filtrar_por_usuario "$entrada" ;;
        2) solicitar entrada 'Estado (Z, R o D): ' && filtrar_por_estado "$entrada" ;;
        3)
            solicitar campo 'Campo de consumo (cpu o mem): ' &&
                solicitar limite 'Cantidad de resultados (1–1000): ' &&
                filtrar_por_consumo "$campo" "$limite"
            ;;
        0) return 0 ;;
        *) error 'Opción inválida.' ;;
    esac
}

menu_busqueda() {
    local opcion texto
    printf '\n1. Coincidencia parcial del nombre\n2. Nombre exacto del binario\n0. Volver\n'
    solicitar opcion 'Tipo de búsqueda: ' || return 1
    case $opcion in
        1) solicitar texto 'Texto literal: ' && buscar_parcial "$texto" ;;
        2) solicitar texto 'Nombre del binario: ' && buscar_exacto "$texto" ;;
        0) return 0 ;;
        *) error 'Opción inválida.' ;;
    esac
}

menu_control() {
    local opcion pid inicio accion descripcion respuesta nuevo anterior codigo
    printf '\n1. Reducir prioridad\n2. Pausar\n3. Reanudar\n4. Finalizar\n0. Volver\n'
    solicitar opcion 'Acción de control: ' || return 1
    case $opcion in
        1) accion=RENICE; descripcion='Reducir la prioridad de CPU con renice.' ;;
        2) accion=SIGSTOP; descripcion='Enviar SIGSTOP para pausar el proceso.' ;;
        3) accion=SIGCONT; descripcion='Enviar SIGCONT para reanudar el proceso.' ;;
        4) accion=SIGTERM; descripcion='Enviar SIGTERM y esperar hasta 3 segundos.' ;;
        0) return 0 ;;
        *) error 'Opción inválida.'; return 1 ;;
    esac

    solicitar pid 'PID: ' || return 1
    if ! inicio=$(identidad_para_control "$pid") || ! mostrar_arbol "$pid"; then
        resultado_control "$pid" "$accion" RECHAZADA 1 'Vuelve a consultar el PID antes de continuar.'
        return $?
    fi
    printf '\n%s\n' "$descripcion"
    if [[ $accion == RENICE ]]; then
        if ! anterior=$(leer_nice_pid "$pid"); then
            resultado_control "$pid" "$accion" ERROR 1 'No se pudo leer la prioridad actual.'
            return $?
        fi
        if ((anterior == 19)); then
            resultado_control "$pid" "$accion" RECHAZADA 1 'El proceso ya tiene nice 19.'
            return $?
        fi
        printf 'Nice actual: %s. El nuevo valor debe ser mayor.\n' "$anterior"
        solicitar nuevo 'Nice nuevo: ' || return 1
        if ! nice_valido "$nuevo" || ((nuevo <= anterior)); then
            resultado_control "$pid" "$accion" RECHAZADA 1 'Escribe un entero mayor que el valor actual y como máximo 19.'
            return $?
        fi
    fi
    if ! solicitar respuesta "¿Confirmas $accion para el PID $pid? [s/N] " || ! confirmar "$respuesta"; then
        resultado_control "$pid" "$accion" CANCELADA 1 'Acción cancelada.'
        return $?
    fi

    case $accion in
        RENICE) reducir_prioridad "$pid" "$nuevo" "$inicio" ;;
        SIGSTOP) pausar_proceso "$pid" "$inicio" ;;
        SIGCONT) reanudar_proceso "$pid" "$inicio" ;;
        SIGTERM)
            if finalizar_proceso "$pid" 3 "$inicio"; then return 0; else codigo=$?; fi
            ((codigo == 2)) || return 1
            if ! mostrar_arbol "$pid"; then forzar_finalizacion "$pid" no; return 1; fi
            printf '\nSIGKILL cierra el proceso de inmediato y no permite guardar datos.\n'
            solicitar respuesta "¿Confirmas SIGKILL para el PID $pid? [s/N] " || respuesta=
            forzar_finalizacion "$pid" "$respuesta"
            ;;
    esac
}

menu_monitor() {
    local opcion valor intervalo
    printf '\n1. Vigilar un PID\n2. Vigilar un usuario\n0. Volver\n'
    solicitar opcion 'Tipo de monitor: ' || return 1
    case $opcion in
        1) solicitar valor 'PID: ' || return 1 ;;
        2) solicitar valor 'Nombre del usuario: ' || return 1 ;;
        0) return 0 ;;
        *) error 'Opción inválida.'; return 1 ;;
    esac
    solicitar intervalo 'Intervalo en segundos (1–3600): ' || return 1
    if [[ $opcion == 1 ]]; then
        monitor_pid "$valor" "$intervalo"
    else
        monitor_usuario "$valor" "$intervalo"
    fi
}

menu_principal() {
    local opcion pid tecla
    while :; do
        mostrar_identidad
        printf '%s\n' '1. Filtrar procesos' '2. Buscar procesos' '3. Ver el árbol de un PID' \
            '4. Inspeccionar archivos abiertos' '5. Auditar conexiones y puertos' \
            '6. Controlar un proceso' '7. Monitor en tiempo real' '8. Ayuda y créditos' '0. Salir'
        solicitar opcion 'Opción: ' || { printf '\n'; return 0; }
        case $opcion in
            1) menu_filtros ;;
            2) menu_busqueda ;;
            3) solicitar pid 'PID: ' && mostrar_arbol "$pid" ;;
            4) solicitar pid 'PID: ' && mostrar_archivos "$pid" ;;
            5) solicitar pid 'PID: ' && auditar_red "$pid" ;;
            6) menu_control ;;
            7) menu_monitor ;;
            8) mostrar_ayuda ;;
            0) printf 'Asistente cerrado.\n'; return 0 ;;
            *) error 'Opción inválida. Elige un número del 0 al 8.' ;;
        esac
        solicitar tecla $'\nPulsa Enter para volver al menú. ' || { printf '\n'; return 0; }
        printf '\n'
    done
}

main() {
    if ((BASH_VERSINFO[0] < 5)); then
        printf 'Este programa requiere Bash 5 o superior.\n' >&2
        return 1
    fi
    case ${1-} in
        -h|--help) mostrar_ayuda; return $? ;;
        '') ;;
        *) printf 'Argumento inválido. Consulta bash asistente.sh --help.\n' >&2; return 2 ;;
    esac
    cargar_modulos || return 1
    comprobar_entorno || return 1
    trap ':' INT
    menu_principal
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
