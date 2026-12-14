#!/usr/bin/env bash
# Install or uninstall core-toolkit-for-claude skills & hooks for Antigravity (agy)
# without modifying the core-toolkit-for-claude repository.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_TOOLKIT_DIR="$(dirname "$SCRIPT_DIR")"

TOOLKIT_DIR="${TOOLKIT_DIR:-$DEFAULT_TOOLKIT_DIR}"
CONFIG_DIR="${AGY_CONFIG_DIR:-$HOME/.gemini/config}"
CLI_DIR="${AGY_CLI_DIR:-$HOME/.gemini/antigravity-cli}"
DRY_RUN=0
UNINSTALL=0

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Install core-toolkit-for-claude skills, hooks, and status line for Antigravity (agy).

Options:
  --toolkit-dir <path>  Path to core-toolkit-for-claude repo
                        (default: $DEFAULT_TOOLKIT_DIR)
  --config-dir <path>   Antigravity global config directory
                        (default: $HOME/.gemini/config)
  --cli-dir <path>      Antigravity CLI directory (for settings.json & statusline.sh)
                        (default: $HOME/.gemini/antigravity-cli)
  --dry-run             Show planned actions without modifying files
  --uninstall           Remove core-toolkit entries from skills.json, hooks.json,
                        settings.json (statusLine), and delete installed helper scripts
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --toolkit-dir)
            [[ $# -ge 2 ]] || { echo "Error: --toolkit-dir requires a value" >&2; exit 1; }
            TOOLKIT_DIR="$2"
            shift 2
            ;;
        --config-dir)
            [[ $# -ge 2 ]] || { echo "Error: --config-dir requires a value" >&2; exit 1; }
            CONFIG_DIR="$2"
            shift 2
            ;;
        --cli-dir)
            [[ $# -ge 2 ]] || { echo "Error: --cli-dir requires a value" >&2; exit 1; }
            CLI_DIR="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --uninstall)
            UNINSTALL=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if ! command -v jq >/dev/null 2>&1; then
    echo "Error: jq is required but not found in PATH." >&2
    exit 1
fi

# Hook commands and registered skill paths must work from any workspace.
[[ "$CONFIG_DIR" == /* ]] || CONFIG_DIR="$PWD/$CONFIG_DIR"
[[ "$CLI_DIR" == /* ]] || CLI_DIR="$PWD/$CLI_DIR"
[[ "$TOOLKIT_DIR" == /* ]] || TOOLKIT_DIR="$PWD/$TOOLKIT_DIR"
if [[ -d "$TOOLKIT_DIR" ]]; then
    TOOLKIT_DIR="$(cd "$TOOLKIT_DIR" && pwd -P)"
fi

SKILLS_JSON="$CONFIG_DIR/skills.json"
HOOKS_JSON="$CONFIG_DIR/hooks.json"
HOOKS_DIR="$CONFIG_DIR/hooks"
ADAPTER_DST="$HOOKS_DIR/agy-adapter.sh"
ADAPTER_SRC="$SCRIPT_DIR/hooks/agy-adapter.sh"
HOOKS_JSON_SRC="$SCRIPT_DIR/hooks.json"
STATUSLINE_SRC="$SCRIPT_DIR/statusline.sh"
STATUSLINE_DST="$CLI_DIR/core-toolkit-statusline.sh"
SETTINGS_JSON="$CLI_DIR/settings.json"

TOOLKIT_DIR="${TOOLKIT_DIR%/}"
SKILLS_PATH="$TOOLKIT_DIR/components/skills"
HOOKS_PATH="$TOOLKIT_DIR/components/hooks"

write_json_atomic() {
    local target="$1"
    local content="$2"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        printf '[dry-run] Would update %s\n' "$target"
        return 0
    fi
    mkdir -p "$(dirname "$target")"
    local tmp
    tmp="$(mktemp "${target}.tmp.XXXXXX")"
    printf '%s\n' "$content" > "$tmp"
    mv "$tmp" "$target"
}

read_config() {
    local target="$1"
    if [[ -L "$target" || ( -e "$target" && ! -f "$target" ) ]]; then
        printf 'Error: Configuration path must be a regular file: %s\n' "$target" >&2
        return 1
    fi
    if [[ ! -e "$target" ]]; then
        printf '%s\n' '{}'
        return
    fi
    if ! jq -ces 'if length == 1 and (.[0] | type == "object") then .[0] else error("expected one JSON object") end' "$target"; then
        printf 'Error: Invalid configuration in %s\n' "$target" >&2
        return 1
    fi
}

install_executable() {
    local target="$1"
    shift
    if [[ "$DRY_RUN" -eq 1 ]]; then
        printf '[dry-run] Would install %s\n' "$target"
        return
    fi
    mkdir -p "$(dirname "$target")"
    local tmp
    tmp="$(mktemp "${target}.tmp.XXXXXX")"
    "$@" > "$tmp"
    chmod +x "$tmp"
    mv "$tmp" "$target"
}

remove_helper() {
    local target="$1"
    if [[ "$DRY_RUN" -eq 1 ]]; then
        printf '[dry-run] Would remove %s\n' "$target"
    else
        rm -f "$target"
    fi
}

render_adapter() {
    printf '#!/usr/bin/env bash\n'
    # shellcheck disable=SC2016 # Expand the override when the installed adapter runs.
    printf 'TOOLKIT_HOOKS=${TOOLKIT_HOOKS:-%q}\n' "$HOOKS_PATH"
    tail -n +2 "$ADAPTER_SRC"
}

# Read every config and prepare every merge before touching installed files.
base_skills="$(read_config "$SKILLS_JSON")"
base_hooks="$(read_config "$HOOKS_JSON")"
base_settings="$(read_config "$SETTINGS_JSON")"
if ! jq -e '.entries == null or (.entries | type == "array" and all(.[]; type == "object"))' \
    <<< "$base_skills" >/dev/null; then
    printf 'Error: Invalid entries in %s\n' "$SKILLS_JSON" >&2
    exit 1
fi

# Use a distinct helper filename and preserve any status line already configured.
# Single quotes protect paths containing spaces and other shell metacharacters.
statusline_cmd="'${STATUSLINE_DST//\'/\'\\\'\'}'"
statusline_config="$(jq -cn --arg cmd "$statusline_cmd" '{type:"command", command:$cmd, enabled:true}')"

# A named Antigravity group can contain user-added events and settings. Only
# add or remove handlers that exactly match entries from the shipped config.
update_hooks() {
    jq -cs --arg action "$1" '
        if length != 2 or (.[1]."core-toolkit" | type != "object") then
            error("expected a core-toolkit hook group")
        else
            .[1]."core-toolkit" as $shipped
            | .[0]
            | if $action == "remove" and (has("core-toolkit") | not) then .
            else
                ."core-toolkit" |= (
                    . // {}
                    | reduce ($shipped | to_entries[]) as $event (.;
                        .[$event.key] as $current
                        | if $action == "add" then
                            .[$event.key] = (($current // []) |
                                reduce $event.value[] as $handler (.;
                                    if index($handler) == null then . + [$handler] else . end))
                        elif $current == null then .
                        else
                            .[$event.key] = ($current - $event.value)
                            | if .[$event.key] == [] and $current != [] then del(.[$event.key]) else . end
                        end
                    )
                )
                | if $action == "remove" and ."core-toolkit" == {} then del(."core-toolkit") else . end
            end
        end
    ' <(printf '%s\n' "$base_hooks") "$HOOKS_JSON_SRC"
}

do_uninstall() {
    local updated_skills updated_hooks updated_settings
    updated_skills="$(jq -c --arg path "$SKILLS_PATH" '
        if (.entries | type) == "array" then
            .entries |= map(select(. != {path: $path}))
        else . end
    ' <<< "$base_skills")"
    updated_hooks="$(update_hooks remove)"
    updated_settings="$(jq -c --argjson managed "$statusline_config" '
        if .statusLine == $managed then del(.statusLine) else . end
    ' <<< "$base_settings")"

    if [[ "$updated_skills" != "$base_skills" ]]; then
        write_json_atomic "$SKILLS_JSON" "$updated_skills"
    fi
    if [[ "$updated_hooks" != "$base_hooks" ]]; then
        write_json_atomic "$HOOKS_JSON" "$updated_hooks"
        if [[ -f "$ADAPTER_DST" && ! -L "$ADAPTER_DST" ]] &&
            jq -e 'any(.. | objects | .command? | strings; contains("agy-adapter.sh")) | not' \
                <<< "$updated_hooks" >/dev/null &&
            cmp -s "$ADAPTER_DST" <(render_adapter); then
            remove_helper "$ADAPTER_DST"
        fi
    fi
    if [[ "$updated_settings" != "$base_settings" ]]; then
        write_json_atomic "$SETTINGS_JSON" "$updated_settings"
    fi
    if [[ "$updated_settings" != "$base_settings" && -f "$STATUSLINE_DST" && ! -L "$STATUSLINE_DST" ]] &&
        cmp -s "$STATUSLINE_DST" "$STATUSLINE_SRC"; then
        remove_helper "$STATUSLINE_DST"
    fi
}

do_install() {
    if [[ ! -d "$SKILLS_PATH" || ! -d "$HOOKS_PATH" ]]; then
        printf 'Error: Expected components/skills and components/hooks under %s\n' "$TOOLKIT_DIR" >&2
        exit 1
    fi
    if [[ ! -f "$ADAPTER_SRC" || ! -f "$HOOKS_JSON_SRC" || ! -f "$STATUSLINE_SRC" ]]; then
        printf 'Error: Source files missing under %s\n' "$SCRIPT_DIR" >&2
        exit 1
    fi

    local merged_skills merged_hooks merged_settings
    local install_adapter=1
    if [[ -e "$ADAPTER_DST" || -L "$ADAPTER_DST" ]]; then
        if [[ -L "$ADAPTER_DST" || ! -f "$ADAPTER_DST" ]] ||
            ! cmp -s "$ADAPTER_DST" <(render_adapter); then
            printf 'Error: Existing adapter differs from the installer copy: %s\n' "$ADAPTER_DST" >&2
            exit 1
        fi
        install_adapter=0
    fi
    merged_skills="$(jq -c --arg path "$SKILLS_PATH" '
        .entries = ((.entries // []) |
            if any(.[]; .path == $path) then . else . + [{path: $path}] end)
    ' <<< "$base_skills")"
    merged_hooks="$(update_hooks add)"

    merged_settings="$base_settings"
    local install_statusline=0
    if [[ ! -e "$STATUSLINE_DST" && ! -L "$STATUSLINE_DST" ]] &&
        jq -e --argjson managed "$statusline_config" \
            '(has("statusLine") | not) or .statusLine == $managed' <<< "$base_settings" >/dev/null; then
        merged_settings="$(jq -c --argjson managed "$statusline_config" '.statusLine = $managed' <<< "$base_settings")"
        install_statusline=1
    else
        printf 'Keeping existing status line configuration or helper.\n'
    fi

    if [[ "$merged_skills" != "$base_skills" ]]; then
        write_json_atomic "$SKILLS_JSON" "$merged_skills"
    fi
    if [[ "$install_adapter" -eq 1 ]]; then
        install_executable "$ADAPTER_DST" render_adapter
    fi
    if [[ "$merged_hooks" != "$base_hooks" ]]; then
        write_json_atomic "$HOOKS_JSON" "$merged_hooks"
    fi
    if [[ "$install_statusline" -eq 1 ]]; then
        install_executable "$STATUSLINE_DST" cat "$STATUSLINE_SRC"
    fi
    if [[ "$merged_settings" != "$base_settings" ]]; then
        write_json_atomic "$SETTINGS_JSON" "$merged_settings"
    fi
}

if [[ "$UNINSTALL" -eq 1 ]]; then
    do_uninstall
else
    do_install
fi
