# ==============================================
# sublime_text_stack
# zsh commands to stash/restore Sublime Text sessions like `git stash`
# https://github.com/glucose6126/sublime_text_stack
#
# Usage: source this file in zsh to register the st-* commands.
#   source /path/to/sublime-stash.sh
# Run `st-help` for the command list.
# ==============================================

# ---- Output helpers (defined only if absent: avoids clobbering an existing env) ----
if ! typeset -f _glu_info > /dev/null 2>&1; then
    _glu_info()    { printf "\033[1;34m[INFO]\033[0m %s\n" "$1"; }
    _glu_success() { printf "\033[1;32m[OK]\033[0m %s\n" "$1"; }
    _glu_warn()    { printf "\033[1;33m[WARN]\033[0m %s\n" "$1"; }
    _glu_error()   { printf "\033[1;31m[ERR]\033[0m %s\n" "$1"; }
    _glu_confirm() {
        local msg="${1:-Continue?}"
        read -q "reply?$msg [y/N] " && echo
        [[ "$reply" == "y" ]]
    }
fi

# ==============================================
# Sublime Text Session Stash
# Error -600 fix (lsappinfo) + named stash + extended commands
# ==============================================

ST_STASH_DIR="$HOME/.subl_stash_stack"
ST_APP_NAME="Sublime Text"      # for open -a / osascript / lsappinfo (display name)
ST_PROC_NAME="sublime_text"     # for pgrep / killall (real process name, ST4 Build 4xxx)
mkdir -p "$ST_STASH_DIR"

# Auto-detect the Sublime settings path
if [[ -d "$HOME/Library/Application Support/Sublime Text/Local" ]]; then
    ST_LOCAL_DIR="$HOME/Library/Application Support/Sublime Text/Local"
elif [[ -d "$HOME/Library/Application Support/Sublime Text 3/Local" ]]; then
    ST_LOCAL_DIR="$HOME/Library/Application Support/Sublime Text 3/Local"
else
    ST_LOCAL_DIR="$HOME/Library/Application Support/Sublime Text/Local"
fi

# Session file patterns (including Backup)
_ST_SESSION_FILES=(
    "Session.sublime_session"
    "Auto Save Session.sublime_session"
    "Backup Session.sublime_session"
    "Backup Auto Save Session.sublime_session"
)

# --- internal: check whether the process is running ---
_st_is_running() {
    pgrep -x "$ST_PROC_NAME" > /dev/null 2>&1
}

# --- internal: wait for Launch Services to fully release ---
# Root cause of Error -600: the process has exited but Launch Services still has it registered
_st_wait_fully_quit() {
    local max_wait=8
    local elapsed=0

    # Phase 1: wait for the process to terminate
    while _st_is_running; do
        sleep 0.3
        elapsed=$(( elapsed + 1 ))
        if (( elapsed > (max_wait * 3) )); then
            killall "$ST_PROC_NAME" 2>/dev/null
            sleep 0.5
            break
        fi
    done

    # Phase 2: wait for Launch Services to release (the key part)
    local ls_count=0
    while lsappinfo info "$ST_APP_NAME" 2>/dev/null | grep -q "pid ="; do
        sleep 0.3
        (( ls_count++ ))
        if (( ls_count > 15 )); then
            _glu_warn "Launch Services is slow to release. Continuing anyway."
            break
        fi
    done
}

# --- internal: quit safely ---
_st_kill_safe() {
    if ! _st_is_running; then
        return 0
    fi

    osascript -e "quit app \"$ST_APP_NAME\"" 2>/dev/null
    _st_wait_fully_quit
}

# --- internal: launch with exponential-backoff retry ---
_st_open_safe() {
    local delays=(0.5 1 2 4)
    local attempt=0

    for delay in "${delays[@]}"; do
        open -a "$ST_APP_NAME" 2>/dev/null
        if [[ $? -eq 0 ]]; then
            return 0
        fi
        (( attempt++ ))
        _glu_warn "Launch attempt $attempt failed (Error -600). Retrying in ${delay}s..."
        sleep "$delay"
    done

    _glu_error "Failed to launch $ST_APP_NAME (after ${#delays[@]} attempts)"
    return 1
}

# --- internal: list stash directories (newest first) ---
_st_list_dirs() {
    local dirs=()
    for d in "$ST_STASH_DIR"/*/; do
        [[ -d "$d" ]] || continue
        # strip the trailing slash for a consistent path
        dirs+=("${d%/}")
    done
    # sort by mtime, newest first
    if (( ${#dirs[@]} > 0 )); then
        printf '%s\n' "${dirs[@]}" | while read -r d; do
            echo "$(stat -f '%m' "$d") $d"
        done | sort -rn | sed 's/^[0-9]* //'
    fi
}

# --- internal: find a stash path by name ---
_st_find_stash() {
    local name="$1"
    local target="$ST_STASH_DIR/$name"
    if [[ -d "$target" ]]; then
        echo "$target"
        return 0
    fi
    return 1
}

# --- internal: move session files out (backup) ---
_st_backup_sessions() {
    local dest="$1"
    local moved=0
    for f in "${_ST_SESSION_FILES[@]}"; do
        if [[ -f "$ST_LOCAL_DIR/$f" ]]; then
            mv "$ST_LOCAL_DIR/$f" "$dest/" 2>/dev/null
            (( moved++ ))
        fi
    done
    echo "$moved"
}

# --- internal: restore session files ---
_st_restore_sessions() {
    local src="$1"
    for f in "${_ST_SESSION_FILES[@]}"; do
        [[ -f "$src/$f" ]] && mv "$src/$f" "$ST_LOCAL_DIR/" 2>/dev/null
    done
}

# --- internal: delete session files ---
_st_clear_sessions() {
    for f in "${_ST_SESSION_FILES[@]}"; do
        rm -f "$ST_LOCAL_DIR/$f"
    done
}

# ==============================================
# Public Commands
# ==============================================

# --- st-push [name] : save the current session ---
function st-push() {
    local name="${1:-$(date +%Y%m%d_%H%M%S)}"
    local stash_folder="$ST_STASH_DIR/$name"

    # handle name collisions
    if [[ -d "$stash_folder" ]]; then
        local i=2
        while [[ -d "${stash_folder}-${i}" ]]; do (( i++ )); done
        stash_folder="${stash_folder}-${i}"
        name="${name}-${i}"
    fi

    _glu_info "Quitting Sublime Text..."
    _st_kill_safe

    mkdir -p "$stash_folder"
    local count=$(_st_backup_sessions "$stash_folder")

    if (( count > 0 )); then
        # write metadata (only when session files exist)
        printf '{"name":"%s","created":"%s","files":%d}\n' \
            "$(printf '%s' "$name" | sed 's/["\\]/\\&/g')" \
            "$(date -Iseconds)" "$count" > "$stash_folder/.stash_meta"
        _glu_success "Stashed: $name ($count files)"
    else
        _glu_warn "No session files to save."
        rm -rf "$stash_folder"
    fi

    _st_open_safe
}

# --- st-pop [name] : restore a session ---
function st-pop() {
    local stash_folder=""

    if [[ -n "$1" ]]; then
        stash_folder=$(_st_find_stash "$1")
        if [[ -z "$stash_folder" ]]; then
            _glu_error "Stash '$1' not found."
            return 1
        fi
    else
        stash_folder=$(_st_list_dirs | head -1)
        if [[ -z "$stash_folder" ]]; then
            _glu_warn "Stash stack is empty."
            return 1
        fi
    fi

    local stash_name=$(basename "$stash_folder")
    _glu_info "Quitting Sublime Text..."
    _st_kill_safe

    _st_clear_sessions
    _st_restore_sessions "$stash_folder"

    # clean up the stash directory (including .stash_meta)
    rm -f "$stash_folder/.stash_meta"
    rmdir "$stash_folder" 2>/dev/null || rm -rf "$stash_folder"

    _glu_success "Restored: $stash_name"
    _st_open_safe
}

# --- st-list : list stashes ---
function st-list() {
    local dirs=()
    while IFS= read -r d; do
        [[ -n "$d" ]] && dirs+=("$d")
    done < <(_st_list_dirs)

    if (( ${#dirs[@]} == 0 )); then
        _glu_warn "Stash stack is empty."
        return 0
    fi

    printf "\033[1m  #  %-20s  %-20s  %s\033[0m\n" "Name" "Date" "Files"
    printf "  ─  %-20s  %-20s  %s\n" "────────────────────" "────────────────────" "─────"

    local idx=1
    for d in "${dirs[@]}"; do
        local name=$(basename "$d")
        local meta="$d/.stash_meta"
        local date_str="-"
        local file_count=0

        if [[ -f "$meta" ]]; then
            date_str=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get('created','')[:19].replace('T',' '))" "$meta" 2>/dev/null || echo "-")
            file_count=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get('files',0))" "$meta" 2>/dev/null || echo "?")
        else
            # no metadata: count the files directly (glob array)
            local _session_files=("$d"/*.sublime_session)
            if [[ -e "${_session_files[0]}" ]]; then
                file_count=${#_session_files[@]}
            else
                file_count=0
            fi
            date_str=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M' "$d" 2>/dev/null || echo "-")
        fi

        printf "  %d  %-20s  %-20s  %s\n" "$idx" "$name" "$date_str" "${file_count} files"
        (( idx++ ))
    done
}

# --- st-drop [name] : delete a stash (without restoring) ---
function st-drop() {
    local stash_folder=""

    if [[ -n "$1" ]]; then
        stash_folder=$(_st_find_stash "$1")
    else
        stash_folder=$(_st_list_dirs | head -1)
    fi

    if [[ -z "$stash_folder" || ! -d "$stash_folder" ]]; then
        _glu_error "No stash to delete."
        return 1
    fi

    local stash_name=$(basename "$stash_folder")
    _glu_confirm "Delete stash '$stash_name'?" || return 0

    rm -rf "$stash_folder"
    _glu_success "Dropped: $stash_name"
}

# --- st-swap : swap the current session <-> the latest stash ---
function st-swap() {
    local last=$(_st_list_dirs | head -1)
    if [[ -z "$last" ]]; then
        _glu_warn "No stash to swap with."
        return 1
    fi

    local last_name=$(basename "$last")
    _glu_info "Swap: current session <-> $last_name"

    _st_kill_safe

    # move the current session into a temp directory
    local tmp_dir=$(mktemp -d)
    for f in "${_ST_SESSION_FILES[@]}"; do
        [[ -f "$ST_LOCAL_DIR/$f" ]] && mv "$ST_LOCAL_DIR/$f" "$tmp_dir/"
    done

    # stash -> current
    _st_restore_sessions "$last"

    # temp -> stash (array-based)
    for f in "${_ST_SESSION_FILES[@]}"; do
        [[ -f "$tmp_dir/$f" ]] && mv "$tmp_dir/$f" "$last/"
    done
    rmdir "$tmp_dir" 2>/dev/null || rm -rf "$tmp_dir"

    # update metadata (preserve the original created timestamp)
    local _swap_files=("$last"/*.sublime_session)
    local count=0
    [[ -e "${_swap_files[0]}" ]] && count=${#_swap_files[@]}
    local orig_created=""
    if [[ -f "$last/.stash_meta" ]]; then
        orig_created=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d.get('created',''))" "$last/.stash_meta" 2>/dev/null)
    fi
    local created="${orig_created:-$(date -Iseconds)}"
    printf '{"name":"%s","created":"%s","files":%d,"swapped":"%s"}\n' \
        "$(printf '%s' "$last_name" | sed 's/["\\]/\\&/g')" \
        "$created" "$count" "$(date -Iseconds)" > "$last/.stash_meta"

    _glu_success "Swapped with: $last_name"
    _st_open_safe
}

# --- st-reset : emergency reset ---
function st-reset() {
    _glu_warn "This will completely reset the current session."
    _glu_confirm "Are you sure?" || return 0

    _st_kill_safe
    _st_clear_sessions
    _glu_success "Reset complete."
    _st_open_safe
}

# --- st-help : usage ---
function st-help() {
    cat <<'HELP'
Sublime Text Session Stash

  st-push [name]    Save the current session (timestamp if name omitted)
  st-pop  [name]    Restore a session (latest stash if name omitted)
  st-list           List saved stashes
  st-drop [name]    Delete a stash (without restoring)
  st-swap           Swap current session <-> latest stash
  st-reset          Emergency reset (delete current session)
  st-help           This help
HELP
}
