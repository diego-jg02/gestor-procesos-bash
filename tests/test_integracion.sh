#!/usr/bin/env bash

RAIZ=$(cd -- "${BASH_SOURCE[0]%/*}/.." && pwd -P) || exit 1
APROBADAS=0
FALLIDAS=0
TEMPORAL=$(mktemp -d) || exit 1
ASISTENTE_LOG_ARCHIVO=$TEMPORAL/acciones.log
PID_PRUEBA=

trabajo_activo() {
    local pid=$1 trabajos
    trabajos=$(jobs -pr; jobs -ps)
    [[ $'\n'$trabajos$'\n' == *$'\n'"$pid"$'\n'* ]]
}

limpiar_prueba() {
    local pid=$PID_PRUEBA
    PID_PRUEBA=
    [[ -n $pid ]] || return 0
    if trabajo_activo "$pid"; then kill -KILL -- "$pid" 2>/dev/null || :; fi
    wait "$pid" 2>/dev/null || :
}

limpiar() {
    limpiar_prueba
    rm -r -- "$TEMPORAL"
}
trap limpiar EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

registrar_prueba() {
    local caso=$1 esperado=$2 codigo=0
    shift 2
    "$@" || codigo=$?
    if [[ $codigo == "$esperado" ]]; then
        printf 'OK    %s\n' "$caso"
        APROBADAS=$((APROBADAS + 1))
    else
        printf 'FALLO %s (esperado %s, obtenido %s)\n' "$caso" "$esperado" "$codigo" >&2
        FALLIDAS=$((FALLIDAS + 1))
    fi
}

estado_prueba() {
    local etiqueta estado
    while read -r etiqueta estado _; do
        if [[ $etiqueta == State: ]]; then
            printf '%s\n' "$estado"
            return 0
        fi
    done < "/proc/$PID_PRUEBA/status"
    return 1
}

es_igual() {
    [[ $1 == "$2" ]]
}

pid_vivo() {
    trabajo_activo "$PID_PRUEBA"
}

registro_incluye() {
    awk -F '\t' -v pid="$1" -v accion="$2" -v resultado="$3" \
        'NF == 5 && $3 == pid && $4 == accion && $5 == resultado { existe=1 } END { exit !existe }' \
        "$ASISTENTE_LOG_ARCHIVO"
}

salida_incluye() {
    [[ $1 == *"$2"* ]]
}

limpieza_omite_recogido() (
    local senalado=0
    : &
    PID_PRUEBA=$!
    wait "$PID_PRUEBA" || return 1
    kill() { senalado=1; }
    limpiar_prueba
    [[ $senalado == 0 && -z $PID_PRUEBA ]]
)

for modulo in utilidades control; do
    if [[ ! -f $RAIZ/lib/$modulo.sh ]]; then
        printf 'FALLO falta lib/%s.sh\n' "$modulo" >&2
        exit 1
    fi
    # shellcheck disable=SC1090,SC1091
    source "$RAIZ/lib/$modulo.sh"
done

registrar_prueba 'SIGSTOP rechaza el PID del asistente' 1 pausar_proceso "$$"
registrar_prueba 'SIGCONT rechaza PID 1' 1 reanudar_proceso 1
registrar_prueba 'SIGTERM rechaza PID negativo' 1 finalizar_proceso -1
registrar_prueba 'SIGKILL requiere un SIGTERM previo vencido' 1 forzar_finalizacion "$$" s
registrar_prueba 'registro conserva un rechazo de control' 0 registro_incluye "$$" SIGSTOP RECHAZADA
registrar_prueba 'limpieza omite el PID de un hijo ya recogido' 0 limpieza_omite_recogido

if [[ $OSTYPE == linux* ]]; then
    sleep 60 &
    PID_PRUEBA=$!
    ANTERIOR=$(ps -o ni= -p "$PID_PRUEBA")
    NUEVO=$((ANTERIOR + 1))

    SALIDA=$(printf '6\n2\n%s\nno\n\n0\n' "$PID_PRUEBA" |
        ASISTENTE_LOG_ARCHIVO="$ASISTENTE_LOG_ARCHIVO" bash "$RAIZ/asistente.sh" 2>&1)
    registrar_prueba 'menú muestra la acción SIGSTOP antes de la decisión' 0 salida_incluye "$SALIDA" 'SIGSTOP'
    registrar_prueba 'menú respeta la negativa y mantiene activo el proceso temporal' 1 es_igual T "$(estado_prueba)"
    registrar_prueba 'menú registra la cancelación de SIGSTOP' 0 registro_incluye "$PID_PRUEBA" SIGSTOP CANCELADA

    registrar_prueba 'SIGSTOP rechaza una identidad anterior del mismo PID' 1 pausar_proceso "$PID_PRUEBA" 0
    registrar_prueba 'identidad incorrecta deja activo el proceso de prueba' 1 es_igual T "$(estado_prueba)"
    registrar_prueba 'SIGSTOP envía una pausa al proceso propio' 0 pausar_proceso "$PID_PRUEBA"
    registrar_prueba '/proc confirma estado T' 0 es_igual T "$(estado_prueba)"
    registrar_prueba 'SIGCONT reanuda el proceso propio' 0 reanudar_proceso "$PID_PRUEBA"
    registrar_prueba '/proc confirma que se dejó el estado T' 1 es_igual T "$(estado_prueba)"
    registrar_prueba 'nice rechaza el valor 20' 1 reducir_prioridad "$PID_PRUEBA" 20
    registrar_prueba 'nice rechaza valores que aumentan prioridad o la dejan igual' 1 reducir_prioridad "$PID_PRUEBA" "$((ANTERIOR))"
    if ((NUEVO <= 19)); then
        registrar_prueba 'renice aumenta nice del proceso propio' 0 reducir_prioridad "$PID_PRUEBA" "$NUEVO"
        LEIDO=$(ps -o ni= -p "$PID_PRUEBA")
        registrar_prueba 'ps confirma el nice solicitado' 0 es_igual "$NUEVO" "$((LEIDO))"
    else
        printf 'OMITIDO cambio de nice: la prueba ya heredó el máximo 19.\n'
    fi
    registrar_prueba 'SIGTERM finaliza el proceso propio' 0 finalizar_proceso "$PID_PRUEBA" 3
    registrar_prueba 'el PID terminó después de SIGTERM' 1 pid_vivo
    registrar_prueba 'registro incluye la acción SIGTERM exitosa' 0 registro_incluye "$PID_PRUEBA" SIGTERM OK
    limpiar_prueba

    bash -c 'trap "" TERM; : > "$1"; exec sleep 60' _ "$TEMPORAL/listo" &
    PID_PRUEBA=$!
    for ((intento=0; intento<40; intento++)); do
        [[ -f $TEMPORAL/listo ]] && break
        sleep 0.05
    done
    registrar_prueba 'SIGTERM señala un proceso que continúa activo' 2 finalizar_proceso "$PID_PRUEBA" 1
    registrar_prueba 'la espera agotada conserva el PID' 0 pid_vivo
    registrar_prueba 'la negativa cancela SIGKILL' 1 forzar_finalizacion "$PID_PRUEBA" no
    registrar_prueba 'el PID continúa activo después de cancelar' 0 pid_vivo
    registrar_prueba 'repitiendo SIGTERM se abre otra opción de cierre' 2 finalizar_proceso "$PID_PRUEBA" 1
    registrar_prueba 'SIGKILL termina el proceso temporal tras confirmar' 0 forzar_finalizacion "$PID_PRUEBA" sí
    registrar_prueba 'el PID terminó después de SIGKILL' 1 pid_vivo
    registrar_prueba 'registro incluye ambos resultados de SIGKILL' 0 registro_incluye "$PID_PRUEBA" SIGKILL CANCELADA
    registrar_prueba 'registro incluye SIGKILL exitoso' 0 registro_incluye "$PID_PRUEBA" SIGKILL OK
    limpiar_prueba
else
    printf 'OMITIDO seguimiento de señales y nice: requiere Linux y /proc.\n'
fi

printf '\n%d aprobadas, %d fallidas.\n' "$APROBADAS" "$FALLIDAS"
((FALLIDAS == 0))
