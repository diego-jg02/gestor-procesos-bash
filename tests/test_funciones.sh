#!/usr/bin/env bash

RAIZ=$(cd -- "${BASH_SOURCE[0]%/*}/.." && pwd -P) || exit 1
APROBADAS=0
FALLIDAS=0
TEMPORAL=$(mktemp -d) || exit 1
PID_PRUEBA= PID_RED=

limpiar_hijo_prueba() {
    local pid=$1 trabajos
    [[ -n $pid ]] || return 0
    trabajos=$(jobs -pr; jobs -ps)
    if [[ $'\n'$trabajos$'\n' == *$'\n'"$pid"$'\n'* ]]; then
        kill -KILL -- "$pid" 2>/dev/null || :
    fi
    wait "$pid" 2>/dev/null || :
}

limpiar_pruebas() {
    limpiar_hijo_prueba "$PID_PRUEBA"
    limpiar_hijo_prueba "$PID_RED"
    rm -r -- "$TEMPORAL"
}
trap limpiar_pruebas EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

aprobada() {
    printf 'OK    %s\n' "$1"
    APROBADAS=$((APROBADAS + 1))
}

fallida() {
    printf 'FALLO %s\n' "$1" >&2
    FALLIDAS=$((FALLIDAS + 1))
}

probar_igual() {
    local caso=$1 esperado=$2 recibido=$3
    if [[ $esperado == "$recibido" ]]; then
        aprobada "$caso"
    else
        fallida "$caso (esperado: $esperado, recibido: $recibido)"
    fi
}

probar_exito() {
    local caso=$1
    shift
    if "$@"; then aprobada "$caso"; else fallida "$caso"; fi
}

probar_fallo() {
    local caso=$1 codigo=0
    shift
    "$@" || codigo=$?
    if ((codigo > 0 && codigo < 126)); then aprobada "$caso"; else fallida "$caso (código $codigo)"; fi
}

cargar() {
    local ruta=$1
    if [[ ! -f $RAIZ/$ruta ]]; then
        fallida "falta $ruta"
        return 1
    fi
    # shellcheck disable=SC1090,SC1091
    source "$RAIZ/$ruta"
}

contiene() {
    [[ $1 == *"$2"* ]]
}

fila_de_pid() {
    awk -v pid="$2" '$1 == pid { visto=1 } END { exit !visto }' <<< "$1"
}

pruebas_utilidades() {
    cargar lib/utilidades.sh || return 0
    probar_exito 'entero positivo acepta 7' es_entero_positivo 7
    probar_fallo 'entero positivo rechaza cero' es_entero_positivo 0
    probar_fallo 'PID rechaza el grupo negativo' pid_existe -1
    probar_fallo 'PID rechaza números fuera del rango' pid_existe 4294967297
    probar_exito 'el proceso de la prueba existe' pid_existe "$$"
    probar_exito 'estado acepta R' estado_valido R
    probar_fallo 'filtro rechaza estado S' estado_valido S
    probar_exito 'porcentaje admite decimales' porcentaje_valido 12.5
    probar_exito 'porcentaje admite 100' porcentaje_valido 100
    probar_fallo 'porcentaje rechaza valores encima de 100' porcentaje_valido 100.1
    probar_fallo 'porcentaje rechaza notación de exponente' porcentaje_valido 1e2
    probar_exito 'confirmación admite s' confirmar s
    probar_exito 'confirmación admite SÍ' confirmar SÍ
    probar_fallo 'confirmación rechaza no' confirmar no
    probar_fallo 'confirmación rechaza vacío' confirmar ''
    probar_exito 'intervalo admite segundos enteros positivos' intervalo_valido 1
    probar_fallo 'intervalo rechaza cero' intervalo_valido 0
    probar_fallo 'intervalo rechaza valores fuera de rango' intervalo_valido 3601

    local respuesta=0
    local ASISTENTE_LOG_ARCHIVO=$TEMPORAL/logs/acciones.log
    probar_exito 'registro crea y agrega una línea TSV' registrar_accion 7 SIGTERM $'ERROR\tpermiso\nprueba'
    if [[ -f $ASISTENTE_LOG_ARCHIVO ]]; then
        respuesta=$(awk -F '\t' 'NR == 1 && NF == 5 && $3 == 7 && $4 == "SIGTERM" && $5 == "ERROR permiso prueba" { correcto=1 } END { print (correcto && NR == 1)+0 }' "$ASISTENTE_LOG_ARCHIVO")
    fi
    probar_igual 'registro conserva cinco campos y una línea' 1 "$respuesta"
}

pruebas_configuracion() {
    cargar config/colores.sh || return 0
    local color
    color=$(NO_COLOR=1 configurar_colores; printf '%s' "${COLOR_TITULO-}")
    probar_igual 'NO_COLOR desactiva ANSI' '' "$color"
}

filas_ordenadas() {
    awk -v columna="$2" 'NR > 1 { if (NF < 7 || (NR > 2 && $columna+0 > anterior)) exit 1; anterior=$columna+0; n++ } END { if (n != 3) exit 1 }' <<< "$1"
}

prueba_seleccion_red() (
    ss() {
        printf '%s\n' 'Netid State Recv-Q Send-Q Local Peer Process' \
            "tcp LISTEN 0 8 127.0.0.1:43210 0.0.0.0:* users:((\"prueba\",pid=$$,fd=8))" \
            "tcp LISTEN 0 8 127.0.0.1:43211 0.0.0.0:* users:((\"otro\",pid=${PREFIJO}9,fd=9))"
    }
    command() {
        if [[ $* == '-v lsof' ]]; then return 1; fi
        builtin command "$@"
    }
    local PREFIJO=$$ salida
    salida=$(auditar_red "$$") || return 1
    [[ $salida == *127.0.0.1:43210* && $salida != *127.0.0.1:43211* ]]
)

prueba_arbol_ps() (
    ps() {
        printf '%s\n' '  1  0 inicio' ' 25  1 padre' ' 42 25 objetivo' ' 43 42 hijo' ' 88 43 nieto' ' 99 25 vecino'
    }
    local salida
    salida=$(arbol_desde_ps 42) || return 1
    [[ $salida == *'PID=1 PPID=0'*'PID=25 PPID=1'*'PID=42 PPID=25'*'Descendencia'*'PID=43 PPID=42'*'PID=88 PPID=43'* \
        && $salida != *'PID=99 '* ]]
)

prueba_archivos_lsof() (
    local caso=$1 salida estado=0
    lsof() {
        printf '%s\n' 'COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME'
        if [[ $caso != denegado ]]; then
            printf '%s\n' "prueba $$ kali 3r REG 0,0 0 12 /tmp/visible"
        fi
        if [[ $caso != completo ]]; then
            printf '%s\n' "prueba $$ kali NOFD DIR 0,0 0 0 /proc/$$/fd (Permission denied)" \
                "prueba $$ kali cwd unknown /proc/$$/cwd (readlink: Permission denied)"
        fi
    }
    archivos_desde_proc() {
        [[ $caso == denegado ]] || return 1
        error 'Acceso denegado a los descriptores en el respaldo.'
    }
    salida=$(mostrar_archivos "$$" 2>&1) || estado=$?
    [[ $salida != *NOFD* && $salida != *unknown* && $salida != *'Permission denied'* ]] || return 1
    case $caso in
        completo) [[ $estado == 0 && $salida == *'/tmp/visible'* && $salida != *'acceso parcial'* ]] ;;
        parcial) [[ $estado == 0 && $salida == *'/tmp/visible'* && $salida == *'acceso parcial'* ]] ;;
        denegado) [[ $estado == 1 && $salida == *'Acceso denegado'* ]] ;;
    esac
)

prueba_escucha_local() {
    local puerto salida intento
    perl -MIO::Socket::INET -e '
        my $servidor = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 0, Listen => 1) or die $!;
        open my $listo, ">", $ARGV[0] or die $!;
        print {$listo} $servidor->sockport, "\n";
        close $listo;
        sleep 60;
    ' "$TEMPORAL/puerto" &
    PID_RED=$!
    for ((intento=0; intento<40; intento++)); do
        [[ -s $TEMPORAL/puerto ]] && break
        sleep 0.05
    done
    read -r puerto < "$TEMPORAL/puerto" || return 1
    salida=$(auditar_red "$PID_RED") || return 1
    [[ $salida == *"127.0.0.1:$puerto"* ]]
}

pruebas_consultas() {
    cargar lib/utilidades.sh || return 0
    local modulo faltantes=0
    for modulo in filtros busqueda arbol archivos red; do
        cargar "lib/$modulo.sh" || faltantes=1
    done
    ((faltantes == 0)) || return 0

    probar_fallo 'consumo rechaza un campo desconocido' filtrar_por_consumo disco 3
    probar_fallo 'consumo rechaza cero resultados' filtrar_por_consumo cpu 0
    probar_fallo 'consumo rechaza un límite fuera de rango' filtrar_por_consumo mem 1001
    probar_fallo 'estado rechaza un estado fuera de la consigna' filtrar_por_estado S
    probar_fallo 'usuario rechaza una opción como entrada' filtrar_por_usuario --help
    probar_fallo 'búsqueda parcial rechaza vacío' buscar_parcial ''
    probar_fallo 'búsqueda exacta rechaza una ruta' buscar_exacto /usr/bin/sleep
    probar_fallo 'árbol rechaza PID negativo' mostrar_arbol -1
    probar_fallo 'archivos rechaza PID negativo' mostrar_archivos -1
    probar_fallo 'auditoría rechaza PID negativo' auditar_red -1
    probar_exito 'ss separa el PID exacto de otros con el mismo prefijo' prueba_seleccion_red
    probar_exito 'árbol de respaldo conserva ancestros y descendientes del PID' prueba_arbol_ps
    probar_exito 'lsof completo conserva la fila accesible' prueba_archivos_lsof completo
    probar_exito 'lsof parcial oculta diagnósticos y conserva la fila accesible' prueba_archivos_lsof parcial
    probar_exito 'lsof denegado comprueba el respaldo y devuelve error' prueba_archivos_lsof denegado

    if [[ $OSTYPE != linux* ]]; then
        printf 'OMITIDO consultas con procesos reales: requieren Linux y /proc.\n'
        return 0
    fi

    local nombre=auditoria_prueba_$$ salida pid_usuario hijo descriptor intento
    ln -s -- "$(command -v sleep)" "$TEMPORAL/$nombre" || { fallida 'crear ejecutable temporal'; return 0; }
    "$TEMPORAL/$nombre" 60 &
    PID_PRUEBA=$!
    for ((intento=0; intento<40; intento++)); do
        [[ -e /proc/$PID_PRUEBA/exe && /proc/$PID_PRUEBA/exe -ef $TEMPORAL/$nombre ]] && break
        sleep 0.05
    done

    salida=$(buscar_parcial "$nombre")
    probar_exito 'búsqueda parcial encuentra un nombre superior a 15 caracteres' fila_de_pid "$salida" "$PID_PRUEBA"
    salida=$(buscar_parcial '.*')
    probar_fallo 'búsqueda parcial trata .* como texto' fila_de_pid "$salida" "$PID_PRUEBA"
    salida=$(buscar_exacto "$nombre")
    probar_exito 'búsqueda exacta encuentra el alias ejecutable' fila_de_pid "$salida" "$PID_PRUEBA"
    salida=$(buscar_exacto sleep)
    probar_exito 'búsqueda exacta encuentra el binario del alias' fila_de_pid "$salida" "$PID_PRUEBA"
    salida=$(buscar_exacto "${nombre}_otro")
    probar_fallo 'búsqueda exacta excluye una coincidencia aproximada' fila_de_pid "$salida" "$PID_PRUEBA"

    pid_usuario=$(id -un)
    salida=$(filtrar_por_usuario "$pid_usuario")
    probar_exito 'filtro del usuario incluye su proceso' fila_de_pid "$salida" "$PID_PRUEBA"
    salida=$(filtrar_por_consumo cpu 3)
    probar_exito 'consumo CPU devuelve tres filas descendentes' filas_ordenadas "$salida" 5
    salida=$(filtrar_por_consumo mem 3)
    probar_exito 'consumo memoria devuelve tres filas descendentes' filas_ordenadas "$salida" 6
    probar_exito 'filtro D funciona aunque no tenga coincidencias' filtrar_por_estado D >/dev/null

    salida=$(mostrar_arbol "$$")
    probar_exito 'árbol incluye el PID solicitado' fila_de_pid "$salida" "$$"
    if hay_comando pstree; then
        hijo="($PID_PRUEBA)"
    else
        hijo="PID=$PID_PRUEBA "
    fi
    probar_exito 'árbol incluye un descendiente conocido' contiene "$salida" "$hijo"

    : > "$TEMPORAL/descriptor visible"
    exec {descriptor}< "$TEMPORAL/descriptor visible"
    salida=$(mostrar_archivos "$$")
    exec {descriptor}<&-
    probar_exito 'archivos muestra un descriptor real' contiene "$salida" 'descriptor visible'

    if command -v perl >/dev/null && (hay_comando ss || hay_comando lsof); then
        probar_exito 'red muestra el puerto real de un proceso de prueba local' prueba_escucha_local
    else
        printf 'OMITIDO puerto local: requiere Perl y ss o lsof.\n'
    fi
}

pruebas_monitor_y_menu() {
    cargar lib/utilidades.sh || return 0
    cargar lib/filtros.sh || return 0
    local salida faltantes=0
    cargar lib/monitor.sh || faltantes=1
    if [[ ! -f $RAIZ/asistente.sh ]]; then
        fallida 'falta asistente.sh'
        faltantes=1
    fi
    ((faltantes == 0)) || return 0

    probar_fallo 'captura por PID rechaza un PID negativo' capturar_pid -1
    probar_fallo 'captura por usuario rechaza una opción' capturar_usuario --help
    probar_fallo 'monitor por PID rechaza intervalo cero' monitor_pid "$$" 0
    probar_fallo 'monitor por usuario rechaza un intervalo fuera de rango' monitor_usuario 'root' 3601

    salida=$(bash "$RAIZ/asistente.sh" --help)
    probar_exito 'ayuda de consola muestra a Melany González' contiene "$salida" 'Melany González'
    probar_exito 'ayuda de consola muestra a Diego González' contiene "$salida" 'Diego González'
    probar_exito 'ayuda explica la interrupción del monitor' contiene "$salida" 'Ctrl+C'

    salida=$(bash -c 'source "$1"; cargar_modulos; printf "9\n\n0\n" | menu_principal' _ "$RAIZ/asistente.sh" 2>&1)
    probar_exito 'menú vuelve a preguntar si la opción no existe' contiene "$salida" 'Opción inválida'
    salida=$(bash -c 'source "$1"; cargar_modulos; menu_principal < /dev/null' _ "$RAIZ/asistente.sh" 2>&1)
    probar_exito 'menú con fin de entrada imprime la opción de salida' contiene "$salida" '0. Salir'

    if [[ $OSTYPE != linux* ]]; then
        printf 'OMITIDO capturas del monitor: requieren Linux y /proc.\n'
        return 0
    fi

    salida=$(capturar_pid "$$")
    probar_exito 'captura por PID contiene siete campos' awk -v pid="$$" '$1 == pid && NF >= 7 { visto=1 } END { exit !visto }' <<< "$salida"
    salida=$(capturar_usuario "$(id -un)")
    probar_exito 'captura por usuario contiene la fila del ejecutor' fila_de_pid "$salida" "$$"
}

modo=${1:-todas}
case $modo in
    utilidades)
        pruebas_utilidades
        pruebas_configuracion
        ;;
    consultas) pruebas_consultas ;;
    monitor) pruebas_monitor_y_menu ;;
    todas)
        pruebas_utilidades
        pruebas_configuracion
        pruebas_consultas
        pruebas_monitor_y_menu
        ;;
    *) fallida "modo desconocido: $modo" ;;
esac
printf '\n%d aprobadas, %d fallidas.\n' "$APROBADAS" "$FALLIDAS"
((FALLIDAS == 0))
