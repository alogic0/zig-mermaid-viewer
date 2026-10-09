#!/bin/sh
set -eu

mermaid_zig_version="0.17.0-dev.1756+613c03321"
mermaid_zig_exe="${ZIG_EXE:-zig}"
if ! command -v "${mermaid_zig_exe}" >/dev/null 2>&1; then
    echo "Zig ${mermaid_zig_version} is required. Set ZIG_EXE or add zig to PATH." >&2
    exit 1
fi

mermaid_actual_zig_version="$("${mermaid_zig_exe}" version)"
if [ "${mermaid_actual_zig_version}" != "${mermaid_zig_version}" ]; then
    echo "required Zig version ${mermaid_zig_version}, found ${mermaid_actual_zig_version} at ${mermaid_zig_exe}" >&2
    exit 1
fi

if [ "$#" -ge 1 ]; then
    case "$1" in
        version)
            shift
            exec "${mermaid_zig_exe}" run tools/package_version.zig -- "$@"
            ;;
        update-font-metrics)
            shift
            if [ "$#" -eq 0 ] && [ ! -f LiberationSans-Regular.ttf ]; then
                mermaid_font=""
                if command -v fc-match >/dev/null 2>&1; then
                    mermaid_font="$(fc-match -f '%{file}' 'Liberation Sans:style=Regular' || true)"
                fi
                if [ "${mermaid_font##*/}" != "LiberationSans-Regular.ttf" ] || [ ! -f "${mermaid_font}" ]; then
                    echo "Pass a TrueType font file to ./build.sh update-font-metrics." >&2
                    exit 1
                fi
                set -- "${mermaid_font}"
            fi
            exec "${mermaid_zig_exe}" run tools/gen_diagram_font_metrics.zig -- "$@"
            ;;
    esac
fi

exec "${mermaid_zig_exe}" build "$@"
