# sublime_text_stack

**A set of zsh commands that stash and restore Sublime Text sessions (your set of open files, folders, and tabs) by name, just like `git stash`.**

When you switch between work contexts (project A, project B, a quick scratch note, …), you can save the whole "set of open windows" without quitting Sublime, then bring it back exactly as it was later. The quit/relaunch logic is designed to avoid **Error -600 (Launch Services not released)**, a common failure when restarting Sublime from a script on macOS.

---

## Supported environment

| Item | Requirement |
|------|-------------|
| **OS** | **macOS only** (both Apple Silicon and Intel). It uses macOS-only tools such as `osascript`, `lsappinfo`, `open -a`, `killall`, and BSD `stat -f`, so it does not work on Linux or Windows. |
| **Shell** | **zsh required.** It uses zsh-only syntax such as `read -q` and array handling. bash is not supported. |
| **Target app** | Verified on **Sublime Text 4 (Build 4xxx)**. It matches the process by its real name `sublime_text`. Sublime Text 3 has settings-path auto-detection too, but it is unverified. |

## Dependencies

Almost nothing to install — most of these ship with macOS.

- **Required (ships with macOS):** `zsh`, `osascript`, `lsappinfo`, `open`, `pgrep`, `killall`, `stat`, `date`, `mktemp`, `sed`, `printf`
- **Optional:** `python3` — used by `st-list` to read each stash's metadata (JSON) and show the creation time and file count as a table. If it is missing, `st-list` automatically falls back to reading the directory info directly.

## Installation

### 1) Clone the repository

```sh
git clone git@github.com:glucose6126/sublime_text_stack.git ~/sublime_text_stack
```

### 2) Source it from `.zshrc`

Add the following line to the end of `~/.zshrc`:

```sh
source ~/sublime_text_stack/sublime-stash.sh
```

### 3) Apply

Open a new terminal, or re-read the config once in your current terminal:

```sh
source ~/.zshrc
```

Run `st-help`; if it prints the command list, installation is complete.

> **Tip** If you use an environment that auto-loads `~/.glucose/*.sh`, you can symlink (`ln -s`) `sublime-stash.sh` into that folder instead. The script guards its `_glu_*` output helpers so they are not redefined if they already exist, so it won't conflict with an existing environment.

## Usage

| Command | Description |
|---------|-------------|
| `st-push [name]` | Save the current session. If you omit the name, it is saved with a timestamp (`YYYYMMDD_HHMMSS`). If the name already exists, it is disambiguated automatically with `-2`, `-3`, … |
| `st-pop [name]` | Restore a session. If you omit the name, it restores the **most recent** stash and removes it from the stack. |
| `st-list` | List saved stashes (name, creation time, file count), newest first. |
| `st-drop [name]` | Delete a stash **without restoring it** (with a confirmation prompt). Defaults to the most recent stash when the name is omitted. |
| `st-swap` | **Swap** the current session with the most recent stash (switch without losing the current session). |
| `st-reset` | Emergency use. Completely reset the current session (with a confirmation prompt). |
| `st-help` | Print a command summary. |

### Examples

```sh
# Save the windows you have open now under the name "projectA"
st-push projectA

# ...after working on something else...
st-list                 # check the saved list
st-pop projectA         # restore the projectA session

# Use it quickly like a stack, without names
st-push                 # save with a timestamp (push)
st-pop                  # restore the most recent one (pop)
```

When you run `st-push` / `st-pop`, Sublime Text is **automatically quit safely and then relaunched.** This is because the session files can only be swapped safely after Sublime has fully terminated.

## How it works & notes

- **Storage location:** stashes are kept under `~/.subl_stash_stack/<name>/` as the session files plus metadata (`.stash_meta`).
- **Session files handled:** `Session.sublime_session`, `Auto Save Session.sublime_session`, and their `Backup …` counterparts — four files in total. They live in `~/Library/Application Support/Sublime Text/Local/`.
- **`st-pop` overwrites the current session without a backup.** To preserve the session you currently have open, either `st-push` it first, or use `st-swap`, which switches without losing the current session.
- **Error -600 avoidance:** on quit it waits until the process is actually gone and until Launch Services has released it (`lsappinfo`). Relaunch retries with exponential backoff (`0.5 → 1 → 2 → 4` seconds).

## Uninstall

Remove the `source …/sublime-stash.sh` line you added to `~/.zshrc`. To also delete saved stashes, remove the `~/.subl_stash_stack/` directory.
