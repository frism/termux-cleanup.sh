#!/data/data/com.termux/files/usr/bin/bash
# Termux Cleanup Script v1.1.0
set -euo pipefail

VERSION="1.1.0"
DRY_RUN=false
VERBOSE=false
AUTO_YES=false
DO_UPDATE=false
MODE="all"
LOG_FILE=""
TOTAL_KB=0
EXCLUDE_PATHS=()

# Colors
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'
    GREEN=$'\033[0;32m'

    YELLOW=$'\033[1;33m'
    CYAN=$'\033[0;36m'
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    NC=$'\033[0m'
else
    RED=''GREEN='' YELLOW='' CYAN='' BOLD='' DIM='' NC=''
fi

usage() {
    cat <<EOF
Termux Cleanup Script v${VERSION}

Usage: $(basename "$0") [OPTIONS]


Options:
    -h, --help          Show this help
    -d, --dry-run       Preview what would be deleted
    -v, --verbose       Show detailed output
    -y, --yes           Skip confirmations
    -l, --log FILE      Log output to file
    -e, --exclude PATH  Exclude path prefix (repeatable)
    --update            Update all packages after cleanup
    --system-only       Clean only system/temp files
    --dev-only          Clean only development caches
    --pkg-only          Clean only package manager caches

Examples:
    $(basename "$0")              # Standard cleanup
    $(basename "$0") -d -v        # Verbose dry run
    $(basename "$0") -y --update  # Auto-yes + update packages
EOF
    exit 0
}

strip_ansi() {
    local s="$1"
    # Strip CSI escape sequences (\033[...m)
    s="${s//$'\033'\[*([0-9;])m/}"
    printf '%s\n' "$s"
}

log() {
    if [[ -n "$LOG_FILE" ]]; then printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$(strip_ansi "$1")" >>"$LOG_FILE"; fi
}

msg() {
    printf '%b\n' "$1"
    log "$1"
}
info() {
    printf '%b\n' "${CYAN}ℹ  $1${NC}"
    log "INFO: $1"
}
success() {
    printf '%b\n' "${GREEN}✓  $1${NC}"
    log "SUCCESS: $1"
}
warn() {
    printf '%b\n' "${YELLOW}⚠  $1${NC}"
    log "WARNING: $1"
}
error() {
    printf '%b\n' "${RED}✗  $1${NC}" >&2
    log "ERROR: $1"
}
debug() {
    if [[ "$VERBOSE" == "true" ]]; then printf '%b\n' "${DIM}🔍 $1${NC}"; fi
    log "DEBUG: $1"
}

get_size_kb() {
    local total=0 kb
    for p in "$@"; do
        [[ -e "$p" || -L "$p" ]] || continue
        kb=$(du -sk -- "$p" 2>/dev/null | awk 'NR==1 {print $1}')
        total=$((total + ${kb:-0}))
    done
    printf '%s\n' "$total"
}

kb_to_human() {
    local kb="${1:-0}"
    if ((kb >= 1048576)); then
        local whole=$((kb / 1048576))
        local tenths=$(((kb % 1048576) * 100 / 1048576))
        printf '%d.%02dGB\n' "$whole" "$tenths"
    elif ((kb >= 1024)); then
        local whole=$((kb / 1024))
        local tenths=$(((kb % 1024) * 10 / 1024))
        printf '%d.%dMB\n' "$whole" "$tenths"
    else
        printf '%dKB\n' "$kb"
    fi
}

confirm() {
    [[ "$AUTO_YES" == "true" ]] && return 0
    printf '%s [y/N] (10s timeout): ' "$1"
    local reply
    if read -t 10 -r reply; then
        [[ "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
    else
        printf '\n'
        warn "Timeout - defaulting to No"
        return 1
    fi
}

is_excluded() {
    local target="$1"
    for exclude in "${EXCLUDE_PATHS[@]+"${EXCLUDE_PATHS[@]}"}"; do
        [[ "$target" == "$exclude" || "$target" == "${exclude%/}/"* ]] && return 0
    done
    return 1
}

clean_targets() {
    local desc="$1"
    shift
    local valid=()

    for p in "$@"; do
        [[ -e "$p" || -L "$p" ]] || continue
        if is_excluded "$p"; then
            debug "Excluded: $p"
            continue
        fi
        valid+=("$p")
    done

    ((${#valid[@]} == 0)) && return 0

    local size_kb
    size_kb=$(get_size_kb "${valid[@]}")
    ((size_kb == 0)) && return 0

    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would clean: $desc ($(kb_to_human "$size_kb"))"
        [[ "$VERBOSE" == "true" ]] && printf '  %s\n' "${valid[@]}"
    else
        debug "Cleaning: $desc"
        rm -rf -- "${valid[@]}" 2>/dev/null || true
        success "Cleaned: $desc ($(kb_to_human "$size_kb"))"
    fi

    TOTAL_KB=$((TOTAL_KB + size_kb))
}

run_cmd() {
    local desc="$1" cmd="$2" ignore_errors="${3:-false}"
    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would run: $desc"
        return 0
    fi
    if eval "$cmd" >/dev/null 2>&1; then
        success "$desc"
    elif [[ "$ignore_errors" == "true" ]]; then
        debug "Skipped/non-zero (ignored): $desc"
    else
        warn "Failed: $desc"
    fi
}

collect_python_artifacts() {
    [[ -d "$HOME" ]] || return 0
    find "$HOME" \
        \( -path "$HOME/storage" -o -path "$HOME/.git" \) -prune -o \
        \( -type d -name "__pycache__" -o -type f -name "*.pyc" \) -print 2>/dev/null || true
}

clean_system() {
    msg "\n${BOLD}${CYAN}🧹 System Cleanup${NC}"

    local tmp_targets=()
    for dir in "${TMPDIR:-}" "/data/data/com.termux/files/usr/tmp"; do
        [[ -n "$dir" && -d "$dir" ]] || continue
        for entry in "$dir"/* "$dir"/.*; do
            base="${entry##*/}"
            [[ "$base" == "." || "$base" == ".." ]] && continue
            [[ -e "$entry" || -L "$entry" ]] && tmp_targets+=("$entry")
        done
    done
    ((${#tmp_targets[@]} > 0)) && clean_targets "Temp files" "${tmp_targets[@]}"

    shopt -s nullglob
    local boot_logs=("$HOME/.termux/boot/"*.log)
    shopt -u nullglob
    ((${#boot_logs[@]} > 0)) && clean_targets "Termux boot logs" "${boot_logs[@]}"

    clean_targets "Shell history" \
        "$HOME/.bash_history" \
        "$HOME/.zsh_history" \
        "$HOME/.python_history"

    clean_targets "Wget/curl logs" \
        "$HOME/wget-log" \
        "$HOME/.wget-hsts"
}

clean_dev() {
    msg "\n${BOLD}${CYAN}💻 Development Cache Cleanup${NC}"

    # Run tool-native cache cleanups first so they don't recreate directories after deletion
    command -v pip >/dev/null 2>&1 && run_cmd "pip cache purge" "pip cache purge" true
    command -v npm >/dev/null 2>&1 && run_cmd "npm cache clean" "npm cache clean --force" true
    command -v yarn >/dev/null 2>&1 && run_cmd "yarn cache clean" "yarn cache clean" true
    command -v cargo >/dev/null 2>&1 && run_cmd "Cargo cache autoclean" "cargo cache --autoclean" true

    # Python bytecode & __pycache__ (skipping storage & .git)
    mapfile -t py_artifacts < <(collect_python_artifacts)
    ((${#py_artifacts[@]} > 0)) && clean_targets "Python __pycache__ & .pyc" "${py_artifacts[@]}"

    # Language & build caches
    clean_targets "npm cache & logs" "$HOME/.npm/_cacache" "$HOME/.npm/_logs"
    clean_targets "Yarn cache" "$HOME/.yarn/cache"
    clean_targets "Cargo registry cache" "$HOME/.cargo/registry/cache"
    clean_targets "Go module cache" "$HOME/go/pkg/mod"
    clean_targets "Ruby gem cache" "$HOME/.gem/cache"
    clean_targets "Gradle caches" "$HOME/.gradle/caches" "$HOME/.gradle/wrapper/dists"
    clean_targets "Maven repository" "$HOME/.m2/repository"

    # General cache last, excluding active package/tool caches already handled
    if [[ -d "$HOME/.cache" ]]; then
        local cache_items=()
        shopt -s nullglob dotglob
        for item in "$HOME/.cache"/*; do
            local name="${item##*/}"
            [[ "$name" == "." || "$name" == ".." ]] && continue
            cache_items+=("$item")
        done
        shopt -u nullglob dotglob
        ((${#cache_items[@]} > 0)) && clean_targets "General cache" "${cache_items[@]}"
    fi
}

clean_packages() {
    msg "\n${BOLD}${CYAN}📦 Package Manager Cleanup${NC}"

    run_cmd "apt-get clean" "apt-get clean" true
    run_cmd "apt-get autoremove" "apt-get autoremove -y" true
    command -v pkg >/dev/null 2>&1 && run_cmd "pkg autoclean" "pkg autoclean" true
}

do_update() {
    msg "\n${BOLD}${CYAN}🔄 Updating Packages${NC}"
    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would run: pkg upgrade -y"
        return 0
    fi
    if ! confirm "Upgrade all Termux packages now?"; then
        warn "Skipped package upgrade"
        return 0
    fi
    pkg upgrade -y && success "Packages updated"
}

set_mode() {
    local new_mode="$1"
    if [[ "$MODE" != "all" && "$MODE" != "$new_mode" ]]; then
        error "Cannot combine --system-only, --dev-only, and --pkg-only"
        exit 1
    fi
    MODE="$new_mode"
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
        -h | --help) usage ;;
        -d | --dry-run) DRY_RUN=true ;;
        -v | --verbose) VERBOSE=true ;;
        -y | --yes) AUTO_YES=true ;;
        -l | --log)
            [[ $# -lt 2 ]] && {
                error "--log requires a file path"
                exit 1
            }
            LOG_FILE="$2"
            shift
            ;;
        -e | --exclude)
            [[ $# -lt 2 ]] && {
                error "--exclude requires a path"
                exit 1
            }
            EXCLUDE_PATHS+=("$2")
            shift
            ;;
        --update) DO_UPDATE=true ;;
        --system-only) set_mode "system" ;;
        --dev-only) set_mode "dev" ;;
        --pkg-only) set_mode "pkg" ;;
        *)
            error "Unknown option: $1"
            usage
            ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"

    msg "${BOLD}${CYAN}🚀 Ultimate Termux Cleanup v${VERSION}${NC}"
    [[ "$DRY_RUN" == "true" ]] && warn "DRY RUN MODE — no files will be deleted"

    case "$MODE" in
    system) clean_system ;;
    dev) clean_dev ;;
    pkg) clean_packages ;;
    all)
        clean_system
        clean_dev
        clean_packages
        ;;
    esac

    [[ "$DO_UPDATE" == "true" ]] && do_update

    msg "\n${BOLD}${GREEN}✅ Cleanup complete! Total freed: $(kb_to_human "$TOTAL_KB")${NC}"
}

main "$@"
