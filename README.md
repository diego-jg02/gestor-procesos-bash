# Asistente de control y auditoría de procesos

Programa de consola en Bash para buscar, inspeccionar, vigilar y controlar procesos en Linux desde un solo menú. Antes de pausar o cerrar un proceso muestra su árbol de procesos, pide confirmación y deja registro de la acción. Proyecto universitario en pareja, Universidad Tecnológica de Panamá, 2026.

**Equipo:** Diego González y Melany González.

![Procesos con mayor consumo de CPU](docs/filtro-consumo.png)

## Qué hace

- Filtra procesos por usuario, por estado (zombi, en ejecución o en espera de disco) o por consumo de CPU y memoria.
- Busca procesos por una parte del nombre o por el nombre exacto del ejecutable.
- Muestra de qué proceso viene cada uno y qué procesos dependen de él.
- Revisa los archivos y las conexiones de red que tiene abiertos un proceso.
- Cambia la prioridad, pausa, reanuda o cierra un proceso, siempre con confirmación.
- Vigila un proceso o un usuario en tiempo real.

![Árbol de un proceso](docs/arbol.png)

## Decisiones de diseño

- **Un módulo por tarea:** cada función vive en su propio archivo dentro de `lib/`, y `asistente.sh` solo los carga y muestra el menú.
- **Ver antes de actuar:** antes de enviar una señal se muestra el árbol del proceso, porque cerrar un proceso padre puede afectar a sus hijos.
- **Comprobar dos veces:** justo antes de actuar se verifica que el PID sigue siendo el mismo proceso, para no cerrar otro que haya reutilizado el número.
- **Procesos protegidos:** el programa no deja tocar el PID 1 ni a sí mismo.
- **Alternativas si falta una herramienta:** sin `pstree` construye el árbol con `ps`, y sin `lsof` lee los archivos abiertos en `/proc`.
- **Registro de acciones:** cada señal enviada queda anotada con fecha, usuario, PID, acción y resultado.

## Requisitos

- Kali Linux con Bash 5 o superior y `/proc` montado.
- `procps` (`ps`), `util-linux` (`renice`), `libc-bin` (`getent`), `awk` y `coreutils`.
- `psmisc` aporta `pstree`. Sin él, el árbol se construye con PID y PPID de `ps`.
- `lsof` amplía la información sobre archivos y sockets. Sin él, los archivos se inspeccionan en `/proc/PID/fd`.
- Para auditoría de red se necesita `ss` (`iproute2`) o `lsof`. Con ambos se muestran las dos vistas cuando tienen resultados.
- `clear` mejora la presentación del monitor en una terminal interactiva. `shellcheck` sirve para la revisión opcional del código.

## Ejecución

Desde la carpeta del proyecto:

```bash
chmod +x asistente.sh tests/*.sh
./asistente.sh
```

```bash
bash asistente.sh --help
NO_COLOR=1 bash asistente.sh
```

| Opción | Función |
| --- | --- |
| 1 | Filtra por usuario efectivo, estado `Z`, `R` o `D`, o los procesos con mayor `%CPU` o `%MEM`. El límite es de 1 a 1000 filas. |
| 2 | Busca texto literal en el nombre del proceso o un nombre exacto de ejecutable. Distingue mayúsculas. Cuando es accesible, también reconoce un alias de lanzamiento que apunta al mismo ejecutable. |
| 3 | Muestra la fila del PID, sus padres y sus descendientes. |
| 4 | Muestra archivos y otros descriptores abiertos visibles para el PID. |
| 5 | Muestra conexiones y puertos TCP/UDP visibles, con direcciones numéricas. |
| 6 | Reduce la prioridad, pausa, reanuda o finaliza. Presenta el árbol y pide confirmación. |
| 7 | Actualiza la captura de un PID o un usuario cada 1 a 3600 segundos. `Ctrl+C` detiene el monitor y vuelve a la aplicación. |
| 8 | Muestra ayuda y créditos. |
| 0 | Sale del asistente. |

`ps` muestra `%CPU` como el uso de CPU acumulado durante la vida del proceso y `%MEM` como el porcentaje de memoria física residente. El monitor refresca esos valores y la lista de procesos en cada intervalo.

## Control y registro

- Un valor `nice` numéricamente mayor reduce la prioridad ordinaria de CPU. El intervalo de `nice` es de `-20` a `19`.
- `SIGSTOP` pausa, `SIGCONT` reanuda y `SIGTERM` solicita la terminación. Un proceso pausado puede necesitar una reanudación para tramitar `SIGTERM`.
- Si el proceso sigue activo después de tres segundos, el menú muestra el árbol de nuevo y pide autorización para enviar `SIGKILL`. Esta señal cierra el proceso de inmediato y puede causar pérdida de datos.
- El PID 1, el propio asistente y los identificadores inválidos están protegidos. Antes de enviar una señal se comprueba que el PID corresponde al inicio observado. Entre la última comprobación y una operación sigue existiendo una ventana breve de reutilización del PID.
- Las restricciones de Linux pueden ocultar procesos, ejecutables, descriptores o asociaciones de red. Aplica los controles sobre un proceso que hayas identificado y puedas gestionar.
- `logs/acciones.log` se crea al registrar la primera acción. Cada línea TSV contiene fecha ISO, usuario, PID, acción y resultado. La variable `ASISTENTE_LOG_ARCHIVO` permite indicar otra ruta, como hacen las pruebas para aislar sus registros.

## Módulos

| Archivo | Función |
| --- | --- |
| `asistente.sh` | Carga los módulos y presenta el menú y las confirmaciones. |
| `config/colores.sh` | Configura colores ANSI para terminales compatibles. |
| `lib/utilidades.sh` | Valida datos, obtiene filas de `ps`, muestra mensajes y escribe el registro. |
| `lib/filtros.sh`, `lib/busqueda.sh` | Seleccionan procesos según los criterios del operador. |
| `lib/arbol.sh`, `lib/archivos.sh`, `lib/red.sh` | Inspeccionan parentescos, descriptores, conexiones y puertos. |
| `lib/control.sh`, `lib/monitor.sh` | Verifican cambios de estado y actualizan las capturas en tiempo real. |

## Pruebas

El proyecto trae dos baterías de pruebas propias que crean procesos temporales y los limpian al terminar. El 21 de diciembre de 2026 pasaron todas en Kali Linux: 60 pruebas de funciones y 31 de integración, sin fallos.

```bash
bash tests/test_funciones.sh
bash tests/test_integracion.sh
find . -type f -name '*.sh' -print0 | xargs -0 -n1 bash -n
shellcheck -x asistente.sh config/*.sh lib/*.sh tests/*.sh
```

El caso de escucha local necesita `perl` con `IO::Socket::INET` y `ss` o `lsof`.
