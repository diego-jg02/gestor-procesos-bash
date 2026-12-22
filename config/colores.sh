#!/usr/bin/env bash

# shellcheck disable=SC2034
configurar_colores() {
    COLOR_TITULO= COLOR_ERROR= COLOR_AVISO= COLOR_FIN=
    if [[ -t 1 && ${TERM-} != dumb && ! ${NO_COLOR+x} ]]; then
        COLOR_TITULO=$'\033[1;36m'
        COLOR_ERROR=$'\033[1;31m'
        COLOR_AVISO=$'\033[1;33m'
        COLOR_FIN=$'\033[0m'
    fi
}
