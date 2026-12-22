#!/usr/bin/env bash

datos_control_pid() {
    local pid=$1 contenido resto
    local -a campos
    { contenido=$(< "/proc/$pid/stat"); } 2>/dev/null || return 1
    # Después del nombre entre paréntesis, estado e inicio son los campos 3 y 22.
    resto=${contenido##*) }
    read -r -a campos <<< "$resto"
    [[ ${campos[19]-} =~ ^[0-9]+$ ]] || return 1
    printf '%s %s\n' "${campos[19]}" "${campos[0]}"
}

identidad_para_control() {
    local pid=${1-} esperada=${2-} datos inicio estado
    if [[ $pid == 1 || $pid == "$$" || $pid == "$BASHPID" ]]; then
        error "El PID $pid está protegido."
        return 1
    fi
    validar_pid_consulta "$pid" || return 1
    datos=$(datos_control_pid "$pid") || { error "El PID $pid desapareció o no se puede leer su identidad."; return 1; }
    read -r inicio estado <<< "$datos"
    case $estado in
        Z|X|x) error "El PID $pid ya terminó."; return 1 ;;
    esac
    if [[ -n $esperada && $inicio != "$esperada" ]]; then
        error "El PID $pid cambió desde la consulta. Vuelve a inspeccionar el proceso."
        return 1
    fi
    printf '%s\n' "$inicio"
}

resultado_control() {
    local pid=$1 accion=$2 resultado=$3 codigo=$4 mensaje=$5
    if ! registrar_accion "$pid" "$accion" "$resultado"; then
        aviso "No se pudo guardar el registro de $accion para el PID $pid."
    fi
    if ((codigo == 0)); then
        printf '%s\n' "$mensaje"
    else
        aviso "$mensaje"
    fi
    return "$codigo"
}

leer_nice_pid() {
    local pid=$1 valor
    valor=$(LC_ALL=C ps -p "$pid" -o ni=) || return 1
    valor=${valor//[[:space:]]/}
    [[ $valor =~ ^-?[0-9]+$ ]] || return 1
    printf '%s\n' "$valor"
}

nice_valido() {
    local valor=${1-}
    [[ $valor =~ ^(-[1-9]|-1[0-9]|-20|[0-9]|1[0-9])$ ]]
}

reducir_prioridad() {
    local pid=${1-} nuevo=${2-} esperada=${3-} inicio anterior actual detalle
    if ! inicio=$(identidad_para_control "$pid" "$esperada"); then
        resultado_control "$pid" RENICE RECHAZADA 1 'No se cambió la prioridad.'
        return $?
    fi
    if ! nice_valido "$nuevo"; then
        resultado_control "$pid" RENICE RECHAZADA 1 'El valor nice debe ser un entero entre -20 y 19.'
        return $?
    fi
    if ! anterior=$(leer_nice_pid "$pid"); then
        resultado_control "$pid" RENICE ERROR 1 "No se pudo leer la prioridad del PID $pid."
        return $?
    fi
    if ((nuevo <= anterior)); then
        resultado_control "$pid" RENICE RECHAZADA 1 "El nuevo valor nice debe ser mayor que $anterior."
        return $?
    fi
    if ! identidad_para_control "$pid" "$inicio" >/dev/null; then
        resultado_control "$pid" RENICE RECHAZADA 1 'No se aplicó renice al PID.'
        return $?
    fi
    if ! detalle=$(unset POSIXLY_CORRECT; LC_ALL=C renice -n "$nuevo" -p "$pid" 2>&1); then
        resultado_control "$pid" RENICE ERROR 1 "No se pudo aplicar renice al PID $pid. $detalle"
        return $?
    fi
    if actual=$(leer_nice_pid "$pid") && [[ $actual == "$nuevo" ]]; then
        resultado_control "$pid" RENICE OK 0 "PID $pid con nice $anterior → $nuevo."
    else
        resultado_control "$pid" RENICE 'ESTADO NO VERIFICADO' 1 "renice se ejecutó, pero el PID $pid ya no muestra nice $nuevo."
    fi
}

esperar_proceso() {
    local pid=$1 identidad=$2 objetivo=$3 decimas=$4 intento datos inicio estado
    for ((intento = 0; intento <= decimas; intento++)); do
        if datos=$(datos_control_pid "$pid"); then
            read -r inicio estado <<< "$datos"
            if [[ $inicio != "$identidad" || $estado == [ZXx] ]]; then
                [[ $objetivo == terminado ]]
                return $?
            fi
            case $objetivo in
                pausado) [[ $estado == T ]] && return 0 ;;
                reanudado) [[ $estado != [Tt] ]] && return 0 ;;
            esac
        elif ! pid_existe "$pid"; then
            [[ $objetivo == terminado ]]
            return $?
        fi
        if ((intento < decimas)); then sleep 0.1; fi
    done
    return 1
}

senal_control() {
    local pid=$1 senal=$2 objetivo=$3 esperada=$4 inicio detalle
    if ! inicio=$(identidad_para_control "$pid" "$esperada"); then
        resultado_control "$pid" "SIG$senal" RECHAZADA 1 'Se rechazó la señal.'
        return $?
    fi
    if ! detalle=$(kill -s "$senal" -- "$pid" 2>&1); then
        resultado_control "$pid" "SIG$senal" ERROR 1 "No se pudo enviar SIG$senal al PID $pid. $detalle"
        return $?
    fi
    if esperar_proceso "$pid" "$inicio" "$objetivo" 30; then
        resultado_control "$pid" "SIG$senal" OK 0 "PID $pid $objetivo."
    else
        resultado_control "$pid" "SIG$senal" 'ESTADO NO VERIFICADO' 1 "Se envió SIG$senal, pero no se confirmó el estado $objetivo del PID $pid."
    fi
}

pausar_proceso() {
    senal_control "${1-}" STOP pausado "${2-}"
}

reanudar_proceso() {
    senal_control "${1-}" CONT reanudado "${2-}"
}

finalizar_proceso() {
    local pid=${1-} espera=${2:-3} esperada=${3-} inicio detalle
    TERMINACION_PENDIENTE_PID= TERMINACION_PENDIENTE_INICIO=
    if ! es_entero_positivo "$espera" || ((${#espera} > 2 || espera > 30)); then
        resultado_control "$pid" SIGTERM RECHAZADA 1 'La espera debe estar entre 1 y 30 segundos.'
        return $?
    fi
    if ! inicio=$(identidad_para_control "$pid" "$esperada"); then
        resultado_control "$pid" SIGTERM RECHAZADA 1 'Se rechazó SIGTERM.'
        return $?
    fi
    if ! detalle=$(kill -s TERM -- "$pid" 2>&1); then
        resultado_control "$pid" SIGTERM ERROR 1 "No se pudo enviar SIGTERM al PID $pid. $detalle"
        return $?
    fi
    if esperar_proceso "$pid" "$inicio" terminado "$((espera * 10))"; then
        resultado_control "$pid" SIGTERM OK 0 "PID $pid terminado."
    elif identidad_para_control "$pid" "$inicio" >/dev/null; then
        TERMINACION_PENDIENTE_PID=$pid TERMINACION_PENDIENTE_INICIO=$inicio
        resultado_control "$pid" SIGTERM 'SIGUE ACTIVO' 2 "El PID $pid sigue activo tras $espera segundos."
    else
        resultado_control "$pid" SIGTERM 'ESTADO NO VERIFICADO' 1 "No se pudo comprobar el estado final del PID $pid."
    fi
}

forzar_finalizacion() {
    local pid=${1-} respuesta=${2-} inicio
    if [[ -z $pid || $pid != "${TERMINACION_PENDIENTE_PID-}" ]]; then
        resultado_control "$pid" SIGKILL RECHAZADA 1 'SIGKILL requiere una espera agotada tras SIGTERM.'
        return $?
    fi
    inicio=$TERMINACION_PENDIENTE_INICIO
    TERMINACION_PENDIENTE_PID= TERMINACION_PENDIENTE_INICIO=
    if ! confirmar "$respuesta"; then
        resultado_control "$pid" SIGKILL CANCELADA 1 'Se canceló el cierre forzado.'
        return $?
    fi
    senal_control "$pid" KILL terminado "$inicio"
}
