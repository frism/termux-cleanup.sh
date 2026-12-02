#!/data/data/com.termux/files/usr/bin/bash
# Ultimate Termux Cleanup Script v1.0
set -euo pipefail

VERSION="1.0.0"
DRY_RUN=false
VERBOSE=false
AUTO_YES=false
LOG_FILE=""
TOTAL_CLEANED=0
EXCLUDE_PATHS=()

# Colors
if [[ -t 1 ]] && [[ -z "${NO_COLOR:-}" ]]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    CYAN='\033[0;36m'
    BOLD='\033[1m'
    DIM='\033[2m'
    NC='\033[0m'
else
    RED=''
    GREEN=''
    YELLOW=''
    CYAN=''
    BOLD=''
    DIM=''
    NC=''
fi

usage() {
    cat <<EOF
Ultimate Termux Cleanup Script v${VERSION}

Usage: $(basename "$0") [OPTIONS]

Options:
    -h, --help          Show this help
    -d, --dry-run       Preview what would be deleted
    -v, --verbose       Show detailed output
    -y, --yes           Skip confirmations
    -l, --log FILE      Log output to file
    --update            Update all packages after cleanup
    --system-only       Clean only system/temp files
    --dev-only          Clean only development caches
    --pkg-only          Clean only package manager caches

Examples:
    $(basename "$0")            # Standard cleanup
    $(basename "$0") -d -v      # Verbose dry run
    $(basename "$0") -y --update  # Auto-yes + update packages
EOF
    exit 0
}

log() { [[ -n "$LOG_FILE" ]] && echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >>"$LOG_FILE" || true; }
msg() {
    echo -e "$1"
    log "${1//$'\033'[*m/}"
}
info() {
    echo -e "${CYAN}ℹ  $1${NC}"
    log "INFO: $1"
}
success() {
    echo -e "${GREEN}✓  $1${NC}"
    log "SUCCESS: $1"
}
warn() {
    echo -e "${YELLOW}⚠  $1${NC}"
    log "WARNING: $1"
}
error() {
    echo -e "${RED}✗  $1${NC}"
    log "ERROR: $1"
}
debug() {
    [[ "$VERBOSE" == "true" ]] && echo -e "${DIM}🔍 $1${NC}"
    log "DEBUG: $1"
}

get_size() {
    [[ -e "$1" ]] && du -sk "$1" 2>/dev/null | cut -f1 || echo 0
}

bytes_to_human() {
    local kb=$1
    if [[ $kb -ge 1048576 ]]; then
        echo "$(echo "scale=2; $kb/1048576" | bc)GB"
    elif [[ $kb -ge 1024 ]]; then
        echo "$(echo "scale=1; $kb/1024" | bc)MB"
    else echo "${kb}KB"; fi
}

confirm() {
    [[ "$AUTO_YES" == "true" ]] && return 0
    echo -n "$1 [y/N] (10s timeout): "
    if read -t 10 -r r; then
        [[ "$r" =~ ^[Yy] ]]
    else
        echo -e "\n${YELLOW}Timeout - defaulting to No${NC}"
        return 1
    fi
}

is_excluded() {
    for exclude in "${EXCLUDE_PATHS[@]}"; do
        [[ "$1" == "$exclude"* ]] && return 0
    done
    return 1
}

clean_paths() {
    local desc="$1"
    shift
    local size=0 paths=()

    for p in "$@"; do
        if [[ -e "$p" ]] && ! is_excluded "$p"; then
            paths+=("$p")
            size=$((size + $(get_size "$p")))
        fi
    done

    [[ $size -eq 0 ]] && return 0

    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would clean: $desc ($(bytes_to_human $size))"
        [[ "$VERBOSE" == "true" ]] && printf '%s\n' "${paths[@]}" | sed 's/^/  /'
    else
        [[ "$VERBOSE" == "true" ]] && info "Cleaning: $desc"
        printf '%s\n' "${paths[@]}" | xargs -I {} rm -rf {} 2>/dev/null || true
        success "Cleaned: $desc ($(bytes_to_human $size))"
    fi
    TOTAL_CLEANED=$((TOTAL_CLEANED + size))
}

run_cmd() {
    local desc="$1" cmd="$2" ignore_errors="${3:-false}"
    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would run: $desc"
    else
        if eval "$cmd" &>/dev/null; then
            success "$desc"
        elif [[ "$ignore_errors" != "true" ]]; then warn "Failed: $desc"; fi
    fi
}

clean_system() {
    msg "\n${BOLD}${CYAN}🧹 System Cleanup${NC}"

    clean_paths "Temp files" $TMPDIR/* /data/data/com.termux/files/usr/tmp/*
    clean_paths "Termux logs" $HOME/.termux/boot/*.log 2>/dev/null || true
    clean_paths "Shell history" $HOME/.bash_history $HOME/.zsh_history $HOME/.python_history

    # Clear logcat-style logs if accessible
    clean_paths "Wget/curl logs" $HOME/wget-log $HOME/.wget-hsts

    run_cmd "Clear apt cache" "apt-get clean" true
    run_cmd "Remove unused packages" "apt-get autoremove -y" true
}

clean_dev() {
    msg "\n${BOLD}${CYAN}💻 Development Cache Cleanup${NC}"

    # Python
    clean_paths "pip cache" $HOME/.cache/pip/*
    clean_paths "__pycache__" $HOME/**/__pycache__ 2>/dev/null || true
    clean_paths ".pyc files" $HOME/**/*.pyc 2>/dev/null || true

    # Node
    clean_paths "npm cache" $HOME/.npm/_cacache/* $HOME/.npm/_logs/*
    clean_paths "yarn cache" $HOME/.yarn/cache/*

    # Rust
    clean_paths "Cargo cache" $HOME/.cargo/registry/cache/*

    # Go
    clean_paths "Go module cache" $HOME/go/pkg/mod/*

    # Ruby
    clean_paths "Gem cache" $HOME/.gem/cache/*

    # Gradle / Maven
    clean_paths "Gradle cache" $HOME/.gradle/caches/* $HOME/.gradle/wrapper/dists/*
    clean_paths "Maven cache" $HOME/.m2/repository/*

    # General
    clean_paths "General cache" $HOME/.cache/*

    command -v npm &>/dev/null && run_cmd "npm cache clean" "npm cache clean --force" true
    command -v yarn &>/dev/null && run_cmd "yarn cache clean" "yarn cache clean" true
    command -v pip &>/dev/null && run_cmd "pip cache purge" "pip cache purge" true
    command -v cargo &>/dev/null && run_cmd "Cargo cache clean" "cargo cache --autoclean" true
}

clean_packages() {
    msg "\n${BOLD}${CYAN}📦 Package Manager Cleanup${NC}"

    run_cmd "apt-get clean" "apt-get clean" true
    run_cmd "apt-get autoremove" "apt-get autoremove -y" true

    if command -v pkg &>/dev/null; then
        run_cmd "pkg autoclean" "pkg autoclean" true
    fi
}

do_update() {
    msg "\n${BOLD}${CYAN}🔄 Updating Packages${NC}"
    if [[ "$DRY_RUN" == "true" ]]; then
        info "[DRY] Would run: pkg upgrade"
    else
        pkg upgrade -y && success "Packages updated"
    fi
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
        -h | --help) usage ;;
        -d | --dry-run) DRY_RUN=true ;;
        -v | --verbose) VERBOSE=true ;;
        -y | --yes) AUTO_YES=true ;;
        -l | --log)
            LOG_FILE="$2"
            shift
            ;;
        -e | --exclude)
            EXCLUDE_PATHS+=("$2")
            shift
            ;;
        --update) DO_UPDATE=true ;;
        --system-only) SYSTEM_ONLY=true ;;
        --dev-only) DEV_ONLY=true ;;
        --pkg-only) PKG_ONLY=true ;;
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

    if [[ "${SYSTEM_ONLY:-}" == "true" ]]; then
        clean_system
    elif [[ "${DEV_ONLY:-}" == "true" ]]; then
        clean_dev
    elif [[ "${PKG_ONLY:-}" == "true" ]]; then
        clean_packages
    else
        clean_system
        clean_dev
        clean_packages
    fi

    [[ "${DO_UPDATE:-}" == "true" ]] && do_update

    msg "\n${BOLD}${GREEN}✅ Cleanup complete! Total freed: $(bytes_to_human $TOTAL_CLEANED)${NC}"
}

main "$@"
