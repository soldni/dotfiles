#!/usr/bin/env bash

# Back up or restore editor configuration and portable agent preferences.

set -euo pipefail

script_dir="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null && pwd )"

usage() {
    echo "Usage: $0 {backup|restore} [code|cursor|fresh|zed|codex|claude|copilot|pi]" >&2
    echo "VS Code/Cursor: extensions.txt, settings.json, and keybindings.json." >&2
    echo "Fresh: config.json, tsconfig.json, and optional init.ts." >&2
    echo "Zed: extensions.txt, settings.json, keymap.json, and optional tasks.json." >&2
    echo "Codex: merge portable config.toml settings, including the sandbox mode." >&2
    echo "Claude/Copilot/Pi merge portable settings.json preferences." >&2
    exit 1
}

[[ $# -ge 1 && $# -le 2 ]] || usage

command="$1"
[[ "$command" == "backup" || "$command" == "restore" ]] || usage

filter_cli="${2:-}"
case "${filter_cli}" in
    ""|code|cursor|fresh|zed|codex|claude|copilot|pi) ;;
    *) usage ;;
esac

# VS Code and Cursor use platform-specific live config directories.
case "${OSTYPE}" in
    darwin*) config_root="${HOME}/Library/Application Support" ;;
    linux*) config_root="${XDG_CONFIG_HOME:-${HOME}/.config}" ;;
    *)
        config_root=""
        echo "Warning: Settings and keyboard shortcuts are unsupported on ${OSTYPE}, skipping them." >&2
        ;;
esac

target_clis=(code cursor fresh zed codex claude copilot pi)
if [[ -n "${filter_cli}" ]]; then
    target_clis=("${filter_cli}")
fi

_merge_codex_settings() {
    local -a runner
    if command -v python3 &>/dev/null && python3 -c 'import tomlkit' 2>/dev/null; then
        runner=(python3)
    elif command -v uv &>/dev/null; then
        runner=(uv run --no-project --with tomlkit python)
    else
        echo "Warning: install uv or Python 3 with tomlkit to sync Codex settings, skipping." >&2
        return 0
    fi

    "${runner[@]}" - "$@" <<'PY'
import os
import stat
import sys
import tempfile
from pathlib import Path

import tomlkit

# Use the same allowlist in both directions. Never copy whole tables or source comments.
thread_limit = "max_concurrent_threads_per_session"
portable = {
    "": (
        "model_reasoning_effort plan_mode_reasoning_effort model_reasoning_summary model_verbosity "
        "service_tier web_search approval_policy approvals_reviewer"
    ),
    "agents": f"enabled {thread_limit} max_depth interrupt_message",
    "features": "memories",
    "memories": "generate_memories use_memories",
    "tui": (
        "animations show_tooltips notifications notification_method notification_condition "
        "alternate_screen status_line terminal_title theme"
    ),
    "desktop": (
        "conversationDetailMode preventSleepWhileRunning ambient-suggestions-enabled "
        "show-context-window-usage enabled-reasoning-efforts usePointerCursors followUpQueueMode"
    ),
}
for mode in ("Light", "Dark"):
    theme = f"desktop.appearance{mode}ChromeTheme"
    portable[theme] = "accent contrast ink opaqueWindows surface"
    portable[theme + ".semanticColors"] = "diffAdded diffRemoved skill"


def parse(path, data):
    try:
        return tomlkit.parse(data)
    except (tomlkit.exceptions.TOMLKitError, UnicodeError) as error:
        sys.exit(f"Error: invalid TOML in {path}: {error}")


def merge(target, updates):
    for key, value in updates.items():
        current = target.get(key)
        if current is None:
            target[key] = value
        elif isinstance(current, dict):
            # Preserve structured local policies when the source has a simple setting.
            if isinstance(value, dict):
                merge(current, value)
        elif not isinstance(value, dict) and current != value:
            target[key] = value


source, dest = (Path(arg).resolve() for arg in sys.argv[1:])
original = dest.read_bytes() if dest.exists() else None
settings = parse(source, source.read_bytes()).unwrap()
document = parse(dest, original or b"")

# Translate built-in profiles only. Custom profiles can contain local paths and network rules.
profiles = {
    "read-only": ":read-only",
    "workspace-write": ":workspace",
    "danger-full-access": ":danger-full-access",
}
profile = profiles.get(settings.get("sandbox_mode"), settings.get("default_permissions"))
updates = {}
if profile in profiles.values():
    # A legacy sandbox_mode takes precedence when present.
    if "sandbox_mode" in document:
        updates["sandbox_mode"] = next(mode for mode, name in profiles.items() if name == profile)
    if "sandbox_mode" not in document or "default_permissions" in document:
        updates["default_permissions"] = profile

# Codex rejects files containing both spellings of the thread limit.
agents = settings.get("agents", {})
if "max_threads" in agents:
    agents.setdefault(thread_limit, agents["max_threads"])

for section, names in portable.items():
    path = section.split(".") if section else []
    values = settings
    for part in path:
        values = values.get(part, {}) if isinstance(values, dict) else {}
    if not isinstance(values, dict):
        continue
    for name in names.split():
        if name not in values:
            continue
        value = values[name]
        string_list = isinstance(value, list) and all(isinstance(item, str) for item in value)
        if not isinstance(value, (str, int, float)) and not string_list:
            continue
        table = updates
        for part in path:
            table = table.setdefault(part, {})
        table[name] = value

if thread_limit in updates.get("agents", {}) and "max_threads" in document.get("agents", {}):
    updates["agents"]["max_threads"] = updates["agents"].pop(thread_limit)

# Check the rendered TOML against a plain dictionary merge before touching the destination.
expected = document.unwrap()
merge(expected, updates)
if expected == document.unwrap():
    print(f"Codex settings already up to date in {dest}.")
    sys.exit(0)

merge(document, updates)
output = tomlkit.dumps(document).encode()
if tomlkit.parse(output).unwrap() != expected:
    sys.exit(f"Error: cannot safely merge Codex settings into {dest}.")

dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=dest.parent) as staging:
    tmp = Path(staging) / "config.toml"
    tmp.write_bytes(output)
    tmp.chmod(stat.S_IMODE(dest.stat().st_mode) if original is not None else 0o600)
    if (dest.read_bytes() if dest.exists() else None) != original:
        sys.exit(f"Error: {dest} changed during the merge. Retry the sync.")
    os.replace(tmp, dest)
access = " (Full Access)" if profile == ":danger-full-access" else ""
print(f"Merged portable Codex settings{access} into {dest}.")
PY
}

_merge_agent_settings() {
    if ! command -v python3 &>/dev/null; then
        echo "Python 3 is required to merge agent preferences." >&2
        return 1
    fi

    python3 - "$@" <<'PY'
import copy
import json
import os
import stat
import sys
import tempfile
from pathlib import Path

# Share user preferences across personal and work machines. Keep model/provider
# choices, per-model tuning, plugins, commands, credentials, and paths local.
# Select individual leaves in both directions, never entire source objects.
portable = {
    "claude": {
        "": (
            "theme effortLevel alwaysThinkingEnabled showTurnDuration spinnerTipsEnabled "
            "terminalProgressBarEnabled reducedMotion skipDangerousModePermissionPrompt"
        ),
        "permissions": "defaultMode",
    },
    "copilot": {
        "": (
            "colorMode theme experimental logLevel reasoningEffort defaultMode "
            "defaultPermissionMode showTipsOnStartup"
        ),
    },
    "pi": {
        "": (
            "theme defaultThinkingLevel steeringMode followUpMode hideThinkingBlock quietStartup "
            "collapseChangelog enableAnalytics enableInstallTelemetry enableSkillCommands "
            "doubleEscapeAction treeFilterMode editorPaddingX outputPad autocompleteMaxVisible "
            "tuiMode fullscreenExitOutput fullscreenScrollbar fullscreenCopyOnSelect"
        ),
        "compaction": "enabled",
        "branchSummary": "skipPrompt",
        "terminal": "showImages clearOnShrink showTerminalProgress",
        "images": "autoResize blockImages",
        "markdown": "mermaid",
        "notices": "cacheMisses cacheWarming compactionCosts reasoningDrops",
    },
}
# Named custom themes may depend on local files or plugins.
builtin_themes = {
    "claude": {"auto", "dark", "light", "dark-ansi", "light-ansi", "dark-daltonized", "light-daltonized"},
    "copilot": {"default", "auto", "system", "dark", "light"},
    "pi": {"dark", "light"},
}


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("duplicate object key")
        result[key] = value
    return result


def invalid_constant(value):
    raise ValueError("non-finite JSON number")


def parse(path, data):
    try:
        result = json.loads(data.decode("utf-8-sig"), object_pairs_hook=unique_object,
                            parse_constant=invalid_constant)
        if not isinstance(result, dict):
            raise ValueError("expected a JSON object")
        return result
    except (ValueError, UnicodeError):
        sys.exit(f"Invalid JSON object in {path}. No settings were written.")


def merge(target, updates):
    for key, value in updates.items():
        if key not in target:
            target[key] = value
        elif isinstance(target[key], dict):
            if isinstance(value, dict):
                merge(target[key], value)
        elif not isinstance(value, dict):
            target[key] = value


tool = sys.argv[1]
source, dest = (Path(arg).resolve() for arg in sys.argv[2:])
settings = parse(source, source.read_bytes())
original = dest.read_bytes() if dest.exists() else None
document = parse(dest, original if original is not None else b"{}")
updates = {}
for section, names in portable[tool].items():
    values = settings.get(section, {}) if section else settings
    if not isinstance(values, dict):
        continue
    for name in names.split():
        value = values.get(name)
        if type(value) not in (str, bool, int, float):
            continue
        if name == "theme":
            if value not in builtin_themes[tool]:
                continue
            existing = document.get(name)
            if existing is not None and (not isinstance(existing, str) or existing not in builtin_themes[tool]):
                continue
        target = updates.setdefault(section, {}) if section else updates
        target[name] = value

expected = copy.deepcopy(document)
merge(expected, updates)
if expected == document:
    print(f"{tool} preferences already up to date in {dest}.")
    sys.exit(0)

output = (json.dumps(expected, indent=2, ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8")
dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(dir=dest.parent) as staging:
    tmp = Path(staging) / "settings.json"
    tmp.write_bytes(output)
    tmp.chmod(stat.S_IMODE(dest.stat().st_mode) if original is not None else 0o600)
    if (dest.read_bytes() if dest.exists() else None) != original:
        sys.exit(f"{dest} changed during the merge. Retry the sync.")
    os.replace(tmp, dest)
print(f"Merged portable {tool} preferences into {dest}.")
PY
}

_zed_ext_sync() {
    python3 - "$@" <<'PY'
import json
import os
import re
import sys


def load_index_extensions(index_path):
    with open(index_path) as f:
        data = json.load(f)
    exts = data.get("extensions", {})
    names = []
    for name, entry in exts.items():
        if isinstance(entry, dict) and entry.get("dev"):
            continue
        names.append(name)
    return sorted(names)


def read_extensions_txt(path):
    names = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            names.append(line)
    seen = set()
    out = []
    for name in names:
        if name not in seen:
            seen.add(name)
            out.append(name)
    return out


def strip_jsonc(text):
    """Strip // and /* */ comments and trailing commas for JSON parsing."""
    out = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == '"':
            j = i + 1
            out.append(c)
            while j < n:
                cj = text[j]
                out.append(cj)
                if cj == "\\":
                    j += 1
                    if j < n:
                        out.append(text[j])
                        j += 1
                    continue
                if cj == '"':
                    j += 1
                    break
                j += 1
            i = j
        elif c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i)
            i = n if j == -1 else j
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            i = n if j == -1 else j + 2
        else:
            out.append(c)
            i += 1
    s = "".join(out)
    return re.sub(r",(\s*[}\]])", r"\1", s)


def find_auto_install_extensions_block(text):
    """Return (start, end) of the auto_install_extensions object value."""
    key = '"auto_install_extensions"'
    idx = text.find(key)
    if idx == -1:
        return None, None
    colon = text.find(":", idx + len(key))
    if colon == -1:
        return None, None
    i = colon + 1
    n = len(text)
    while i < n and text[i] in " \t\r\n":
        i += 1
    if i >= n or text[i] != "{":
        return None, None
    start = i
    depth = 0
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            i += 1
            continue
        if c == "/" and i + 1 < n:
            nc = text[i + 1]
            if nc == "/":
                j = text.find("\n", i)
                i = n if j == -1 else j
                continue
            if nc == "*":
                j = text.find("*/", i + 2)
                i = n if j == -1 else j + 2
                continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return start, i + 1
        i += 1
    return None, None


def detect_key_indent(text):
    m = re.search(r'\n([ \t]+)"auto_install_extensions"', text)
    if m:
        return m.group(1)
    m = re.search(r'\n([ \t]+)"', text)
    if m:
        return m.group(1)
    return "  "


def format_extensions_block(exts, key_indent):
    entry_indent = key_indent + "  "
    if not exts:
        return "{}"
    lines = ["{"]
    for name, value in exts.items():
        val = "true" if value else "false"
        lines.append(f'{entry_indent}"{name}": {val},')
    lines.append(key_indent + "}")
    return "\n".join(lines)


def parse_existing_block(text, start, end):
    if start is None:
        return {}
    raw = text[start:end]
    try:
        parsed = json.loads(strip_jsonc(raw))
        if isinstance(parsed, dict):
            return parsed
    except Exception:
        pass
    return {}


def replace_block(text, new_exts):
    start, end = find_auto_install_extensions_block(text)
    key_indent = detect_key_indent(text)
    new_block = format_extensions_block(new_exts, key_indent)
    if start is not None:
        return text[:start] + new_block + text[end:]

    last = text.rfind("}")
    if last == -1:
        raise ValueError("could not find closing brace in settings.json")
    prefix = text[:last].rstrip()
    if prefix and not prefix.endswith(",") and not prefix.endswith("{"):
        prefix = prefix + ","
    entry = f'\n{key_indent}"auto_install_extensions": {new_block},\n'
    return prefix + entry + text[last:]


def compute_new_exts(wanted, existing):
    wanted_set = set(wanted)
    new_exts = {}
    for name, val in existing.items():
        if name in wanted_set:
            new_exts[name] = val if isinstance(val, bool) else True
    for name in wanted:
        if name not in new_exts:
            new_exts[name] = True
    return new_exts


def skip_ws_comments(text, i):
    n = len(text)
    while i < n:
        c = text[i]
        if c in " \t\r\n":
            i += 1
            continue
        if c == "/" and i + 1 < n:
            nc = text[i + 1]
            if nc == "/":
                j = text.find("\n", i)
                i = n if j == -1 else j
                continue
            if nc == "*":
                j = text.find("*/", i + 2)
                i = n if j == -1 else j + 2
                continue
        break
    return i


def parse_string_end(text, i):
    j = i + 1
    n = len(text)
    while j < n:
        c = text[j]
        if c == "\\":
            j += 2
            continue
        if c == '"':
            return j + 1
        j += 1
    return n


def scan_balanced_end(text, i):
    open_c = text[i]
    close_c = "}" if open_c == "{" else "]"
    depth = 0
    n = len(text)
    in_str = False
    while i < n:
        c = text[i]
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            i += 1
            continue
        if c == "/" and i + 1 < n:
            nc = text[i + 1]
            if nc == "/":
                j = text.find("\n", i)
                i = n if j == -1 else j
                continue
            if nc == "*":
                j = text.find("*/", i + 2)
                i = n if j == -1 else j + 2
                continue
        if c == open_c:
            depth += 1
        elif c == close_c:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return n


def scan_value_end(text, i):
    i = skip_ws_comments(text, i)
    n = len(text)
    if i >= n:
        return i
    c = text[i]
    if c == '"':
        return parse_string_end(text, i)
    if c in "{[":
        return scan_balanced_end(text, i)
    if c == "-" or c.isdigit():
        j = i
        while j < n and text[j] in "-+0123456789.eE":
            j += 1
        return j
    for lit in ("true", "false", "null"):
        if text.startswith(lit, i):
            return i + len(lit)
    return i + 1


def find_root_object_span(text):
    start = text.find("{")
    if start == -1:
        return None, None
    end = scan_balanced_end(text, start)
    return start, end


def find_key_in_object(text, obj_start, obj_end, key):
    i = obj_start + 1
    n = min(obj_end, len(text))
    while i < n:
        i = skip_ws_comments(text, i)
        if i >= n or text[i] == "}":
            break
        if text[i] != '"':
            i += 1
            continue
        key_start = i
        key_end = parse_string_end(text, i)
        try:
            key_name = json.loads(text[key_start:key_end])
        except Exception:
            key_name = None
        i = skip_ws_comments(text, key_end)
        if i >= n or text[i] != ":":
            i = key_end
            continue
        value_start = skip_ws_comments(text, i + 1)
        value_end = scan_value_end(text, value_start)
        if key_name == key:
            return (key_start, value_start, value_end)
        i = value_end
    return None


def find_path_span(text, path_parts):
    root_start, root_end = find_root_object_span(text)
    if root_start is None:
        return None
    obj_start, obj_end = root_start, root_end
    for idx, key in enumerate(path_parts):
        found = find_key_in_object(text, obj_start, obj_end, key)
        if found is None:
            return None
        key_start, value_start, value_end = found
        if idx == len(path_parts) - 1:
            return (key_start, value_start, value_end, obj_start, obj_end)
        if value_start >= len(text) or text[value_start] != "{":
            return None
        obj_start = value_start
        obj_end = scan_value_end(text, value_start)
        if obj_end is None:
            return None
    return None


def detect_object_entry_indent(text, obj_start, obj_end):
    m = re.search(r'\n([ \t]+)"', text[obj_start:obj_end])
    if m:
        return m.group(1)
    return "  "


def insert_key_in_object(text, obj_start, obj_end, key, value_text):
    key_indent = detect_object_entry_indent(text, obj_start, obj_end)
    close_brace = obj_end - 1
    inner = text[obj_start + 1:close_brace].strip()
    prefix = text[:close_brace].rstrip()
    if inner and not prefix.endswith(",") and not prefix.endswith("{"):
        prefix = prefix + ","
    entry = f'\n{key_indent}"{key}": {value_text},\n'
    line_start = text.rfind("\n", 0, close_brace)
    if line_start == -1:
        closing_indent = ""
    else:
        closing_indent_text = text[line_start + 1:close_brace]
        closing_indent = closing_indent_text if closing_indent_text.strip() == "" else ""
    return prefix + entry + closing_indent + text[close_brace:]


def insert_key_at_path(text, path, value_text):
    if len(path) == 1:
        root_start, root_end = find_root_object_span(text)
        if root_start is None:
            return text
        return insert_key_in_object(text, root_start, root_end, path[0], value_text)
    parent = find_path_span(text, path[:-1])
    if parent is None:
        return text
    _p_key_start, p_value_start, p_value_end, _p_parent_start, _p_parent_end = parent
    if p_value_start >= len(text) or text[p_value_start] != "{":
        return text
    return insert_key_in_object(text, p_value_start, p_value_end, path[-1], value_text)


def delete_key_span(text, key_start, value_end):
    n = len(text)
    j = skip_ws_comments(text, value_end)
    end = value_end
    consumed_trailing_comma = False
    if j < n and text[j] == ",":
        end = j + 1
        consumed_trailing_comma = True
    start = key_start
    line_start = text.rfind("\n", 0, key_start)
    consumed_leading_line = False
    if line_start != -1 and text[line_start + 1:key_start].strip() == "":
        start = line_start + 1
        consumed_leading_line = True
    if end < n and text[end] == "\n":
        end += 1
    elif end < n and text[end:end + 2] == "\r\n":
        end += 2
    # For single-line deletions without a trailing comma, also remove the
    # preceding comma to avoid leaving a dangling separator.
    if not consumed_trailing_comma and not consumed_leading_line:
        k = start - 1
        while k >= 0 and text[k] in " \t":
            k -= 1
        if k >= 0 and text[k] == ",":
            start = k
    return text[:start] + text[end:]


def merge_settings_text(base_text, local_text, preserved_paths, drop_missing=False):
    replacements = []
    insertions = []
    deletions = []
    for path_str in preserved_paths:
        path = path_str.split(".")
        local_found = find_path_span(local_text, path)
        if local_found is None:
            if drop_missing:
                base_found = find_path_span(base_text, path)
                if base_found is not None:
                    b_key_start, b_value_start, b_value_end, _b_parent_start, _b_parent_end = base_found
                    deletions.append((b_key_start, b_value_end))
            continue
        _l_key_start, l_value_start, l_value_end, _l_parent_start, _l_parent_end = local_found
        local_value_text = local_text[l_value_start:l_value_end]

        base_found = find_path_span(base_text, path)
        if base_found is not None:
            _b_key_start, b_value_start, b_value_end, _b_parent_start, _b_parent_end = base_found
            if local_value_text != base_text[b_value_start:b_value_end]:
                replacements.append((b_value_start, b_value_end, local_value_text))
        elif not drop_missing:
            insertions.append((path, local_value_text))

    result = base_text
    edits = [(key_start, value_end, None) for key_start, value_end in deletions]
    edits.extend((start, end, new) for start, end, new in replacements)
    for start, end, new in sorted(edits, key=lambda x: x[0], reverse=True):
        if new is None:
            result = delete_key_span(result, start, end)
        else:
            result = result[:start] + new + result[end:]

    for path, value_text in insertions:
        result = insert_key_at_path(result, path, value_text)

    return result


def cmd_merge_settings(base_path, local_path, output_path, preserved_paths):
    drop_missing = False
    paths = []
    for p in preserved_paths:
        if p == "--drop-missing":
            drop_missing = True
        else:
            paths.append(p)
    with open(base_path) as f:
        base_text = f.read()
    if os.path.exists(local_path):
        with open(local_path) as f:
            local_text = f.read()
    else:
        local_text = ""

    merged = merge_settings_text(base_text, local_text, paths, drop_missing=drop_missing)
    os.makedirs(os.path.dirname(output_path) or ".", exist_ok=True)
    if os.path.exists(output_path):
        with open(output_path) as f:
            existing = f.read()
        if existing == merged:
            print("Zed settings already up to date.")
            return 0
    with open(output_path, "w") as f:
        f.write(merged)
    print("Merged Zed settings.")
    return 0


def cmd_backup(index_path, ext_file, settings_path=None):
    installed = []
    if index_path and os.path.exists(index_path):
        try:
            installed = load_index_extensions(index_path)
        except Exception as e:
            print(f"Warning: could not read {index_path}: {e}", file=sys.stderr)
            installed = []

    declared = []
    existing = {}
    text = None
    start = end = None
    if settings_path and os.path.exists(settings_path):
        with open(settings_path) as f:
            text = f.read()
        start, end = find_auto_install_extensions_block(text)
        existing = parse_existing_block(text, start, end)
        declared = list(existing.keys())

    # Union: declared extensions first (preserve intent), then installed-only.
    seen = set()
    names = []
    for name in declared:
        if name not in seen:
            seen.add(name)
            names.append(name)
    for name in sorted(installed):
        if name not in seen:
            seen.add(name)
            names.append(name)

    os.makedirs(os.path.dirname(ext_file) or ".", exist_ok=True)
    with open(ext_file, "w") as f:
        for name in names:
            f.write(name + "\n")
    print(f"Saved {len(names)} extensions.")

    if not settings_path or not os.path.exists(settings_path) or text is None:
        return 0

    # Additive merge: add installed extensions missing from settings.json.
    new_exts = {}
    for name, val in existing.items():
        new_exts[name] = val if isinstance(val, bool) else True
    for name in installed:
        if name not in new_exts:
            new_exts[name] = True

    if start is None and not new_exts:
        return 0
    if start is not None and list(new_exts.keys()) == list(existing.keys()) and new_exts == existing:
        return 0

    new_text = replace_block(text, new_exts)
    if new_text == text:
        return 0
    with open(settings_path, "w") as f:
        f.write(new_text)
    added = [name for name in installed if name not in existing]
    if added:
        print(f"Added {len(added)} missing extension(s) to auto_install_extensions: {', '.join(added)}")
    else:
        print(f"Updated auto_install_extensions with {len(new_exts)} extensions.")
    return 0


def cmd_restore(ext_file, settings_path):
    wanted = read_extensions_txt(ext_file)
    with open(settings_path) as f:
        text = f.read()

    start, end = find_auto_install_extensions_block(text)
    existing = parse_existing_block(text, start, end)
    new_exts = compute_new_exts(wanted, existing)

    if start is None and not new_exts:
        print(f"Zed auto_install_extensions already matches ({len(new_exts)} extensions).")
        return 0
    if start is not None and list(new_exts.keys()) == list(existing.keys()) and new_exts == existing:
        print(f"Zed auto_install_extensions already matches ({len(new_exts)} extensions).")
        return 0

    new_text = replace_block(text, new_exts)
    if new_text == text:
        print(f"Zed auto_install_extensions already matches ({len(new_exts)} extensions).")
        return 0

    with open(settings_path, "w") as f:
        f.write(new_text)
    print(f"Updated auto_install_extensions with {len(new_exts)} extensions.")
    return 0


def main():
    if len(sys.argv) < 2:
        return 2
    cmd = sys.argv[1]
    if cmd == "backup":
        if len(sys.argv) not in (4, 5):
            print("Usage: backup <index.json> <extensions.txt> [settings.json]", file=sys.stderr)
            return 2
        settings_path = sys.argv[4] if len(sys.argv) == 5 else None
        return cmd_backup(sys.argv[2], sys.argv[3], settings_path)
    if cmd == "restore":
        if len(sys.argv) != 4:
            print("Usage: restore <extensions.txt> <settings.json>", file=sys.stderr)
            return 2
        return cmd_restore(sys.argv[2], sys.argv[3])
    if cmd == "merge-settings":
        if len(sys.argv) < 5:
            print("Usage: merge-settings <base.json> <local.json> <output.json> [preserved.path ...]", file=sys.stderr)
            return 2
        return cmd_merge_settings(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5:])
    print(f"Unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
PY
}

for cli in "${target_clis[@]}"; do
    case "${cli}" in
        code) app_name="Code" ;;
        cursor) app_name="Cursor" ;;
        zed) app_name="Zed" ;;
    esac
    if [[ "${cli}" == "codex" ]]; then
        repo_user_dir="${script_dir}/codex"
        live_user_dir="${CODEX_HOME:-${HOME}/.codex}"
        config_files=(config.toml)
    elif [[ "${cli}" == "claude" || "${cli}" == "copilot" || "${cli}" == "pi" ]]; then
        repo_user_dir="${script_dir}/${cli}"
        case "${cli}" in
            claude) live_user_dir="${CLAUDE_CONFIG_DIR:-${HOME}/.claude}" ;;
            copilot) live_user_dir="${COPILOT_HOME:-${HOME}/.copilot}" ;;
            pi) live_user_dir="${PI_CODING_AGENT_DIR:-${HOME}/.pi/agent}" ;;
        esac
        config_files=(settings.json)
    elif [[ "${cli}" == "fresh" ]]; then
        # Keep Fresh outside home-symlink so its config stays as regular files.
        repo_user_dir="${script_dir}/fresh"
        live_user_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/fresh"
        config_files=(config.json tsconfig.json init.ts)
    elif [[ "${cli}" == "zed" ]]; then
        repo_user_dir="${script_dir}/home-symlink/.config/zed"
        live_user_dir="${XDG_CONFIG_HOME:-${HOME}/.config}/zed"
        config_files=(settings.json keymap.json tasks.json)
    else
        repo_user_dir="${script_dir}/home-symlink/Library/Application Support/${app_name}/User"
        live_user_dir="${config_root:+${config_root}/${app_name}/User}"
        config_files=(settings.json keybindings.json)
    fi

    # Config files can be copied even when the editor CLI is unavailable.
    if [[ -n "${live_user_dir}" ]]; then
        if [[ "${command}" == "backup" ]]; then
            source_dir="${live_user_dir}"
            destination_dir="${repo_user_dir}"
        else
            source_dir="${repo_user_dir}"
            destination_dir="${live_user_dir}"
        fi

        # Preserve other local files when migrating a symlinked Fresh directory.
        if [[ "${cli}" == "fresh" && "${command}" == "restore" && -L "${destination_dir}" ]]; then
            fresh_tmp_dir="$(mktemp -d "${destination_dir}.XXXXXX")"
            if [[ -d "${destination_dir}" ]]; then
                cp -RL "${destination_dir}/." "${fresh_tmp_dir}/"
            fi
            rm "${destination_dir}"
            mv "${fresh_tmp_dir}" "${destination_dir}"
        fi

        for config_file in "${config_files[@]}"; do
            source_file="${source_dir}/${config_file}"
            destination_file="${destination_dir}/${config_file}"
            if [[ ! -f "${source_file}" ]]; then
                if [[ "${cli}" == "fresh" && "${config_file}" == "init.ts" ]]; then
                    continue
                fi
                if [[ "${cli}" == "zed" && "${config_file}" == "tasks.json" ]]; then
                    continue
                fi
                echo "Warning: ${source_file} not found, skipping." >&2
                continue
            fi

            if [[ "${cli}" == "codex" ]]; then
                _merge_codex_settings "${source_file}" "${destination_file}"
                continue
            fi
            if [[ "${cli}" == "claude" || "${cli}" == "copilot" || "${cli}" == "pi" ]]; then
                _merge_agent_settings "${cli}" "${source_file}" "${destination_file}"
                continue
            fi

            # Zed settings.json is merged (not plain-copied) so per-machine keys
            # can diverge (e.g. ssh_connections, agent model/provider config).
            if [[ "${cli}" == "zed" && "${config_file}" == "settings.json" ]]; then
                if ! command -v python3 &>/dev/null; then
                    echo "Warning: python3 not found, skipping zed settings.json merge." >&2
                    continue
                fi
                mkdir -p "${destination_dir}"

                zed_live_settings="${live_user_dir}/settings.json"
                zed_repo_settings="${repo_user_dir}/settings.json"

                # Migrate a symlinked live settings.json to a regular file.
                if [[ -L "${zed_live_settings}" ]]; then
                    if [[ -f "${zed_live_settings}" ]]; then
                        cp -p "${zed_live_settings}" "${zed_live_settings}.tmp.$$"
                        rm -f "${zed_live_settings}"
                        mv "${zed_live_settings}.tmp.$$" "${zed_live_settings}"
                    else
                        rm -f "${zed_live_settings}"
                    fi
                    echo "zed settings.json: replaced live symlink with a regular file for per-machine merge."
                fi

                if [[ "${command}" == "backup" ]]; then
                    # base=live (shared settings), local=repo (preserve repo's per-machine keys)
                    # --drop-missing prevents leaking live per-machine values into repo.
                    echo "Merging zed settings (backup, preserving per-machine keys)..."
                    _zed_ext_sync merge-settings "${zed_live_settings}" "${zed_repo_settings}" "${zed_repo_settings}" \
                        --drop-missing \
                        "ssh_connections" "agent_servers" "edit_predictions.provider" \
                        "agent.inline_assistant_model" "agent.default_model"
                else
                    # restore: base=repo (shared settings), local=live (preserve live's per-machine keys)
                    if [[ -f "${zed_live_settings}" ]]; then
                        echo "Merging zed settings (restore, preserving per-machine keys)..."
                        _zed_ext_sync merge-settings "${zed_repo_settings}" "${zed_live_settings}" "${zed_live_settings}" \
                            "ssh_connections" "agent_servers" "edit_predictions.provider" \
                            "agent.inline_assistant_model" "agent.default_model"
                    else
                        echo "Copying ${zed_repo_settings} to ${zed_live_settings}..."
                        mkdir -p "$(dirname "${zed_live_settings}")"
                        cp -p "${zed_repo_settings}" "${zed_live_settings}"
                    fi
                fi
                continue
            fi

            # Remove the link itself, including dangling links from the old tree.
            if [[ "${cli}" == "fresh" && "${command}" == "restore" && -L "${destination_file}" ]]; then
                rm "${destination_file}"
            fi
            # home-symlink.sh may already link the live file to this backup.
            if [[ "${source_file}" -ef "${destination_file}" ]]; then
                echo "${cli} ${config_file} already points to the repo file, skipping."
                continue
            fi

            mkdir -p "${destination_dir}"
            echo "Copying ${source_file} to ${destination_file}..."
            cp "${source_file}" "${destination_file}"
        done
    fi

    # Agent plugins are machine-local. Fresh has no extension list to sync.
    if [[ "${cli}" == "fresh" || "${cli}" == "codex" || "${cli}" == "claude" || "${cli}" == "copilot" || "${cli}" == "pi" ]]; then
        continue
    fi
    ext_file="${repo_user_dir}/extensions.txt"

    if [[ "${cli}" == "zed" ]]; then
        if ! command -v python3 &>/dev/null; then
            echo "Warning: python3 not found, skipping zed extensions ${command}." >&2
            continue
        fi

        zed_index=""
        case "${OSTYPE}" in
            darwin*) zed_index="${HOME}/Library/Application Support/Zed/extensions/index.json" ;;
            linux*) zed_index="${XDG_DATA_HOME:-${HOME}/.local/share}/zed/extensions/index.json" ;;
        esac

        if [[ "$command" == "backup" ]]; then
            mkdir -p "${repo_user_dir}"
            echo "Backing up zed extensions to ${ext_file}..."
            if [[ -f "${repo_user_dir}/settings.json" ]]; then
                _zed_ext_sync backup "${zed_index}" "${ext_file}" "${repo_user_dir}/settings.json"
            elif [[ -f "${live_user_dir}/settings.json" ]]; then
                _zed_ext_sync backup "${zed_index}" "${ext_file}" "${live_user_dir}/settings.json"
            else
                _zed_ext_sync backup "${zed_index}" "${ext_file}"
            fi
            # Keep live settings.json in sync too (without copying per-machine keys).
            if [[ -f "${live_user_dir}/settings.json" && -f "${repo_user_dir}/settings.json" && ! "${live_user_dir}/settings.json" -ef "${repo_user_dir}/settings.json" ]]; then
                _zed_ext_sync backup "${zed_index}" "${ext_file}" "${live_user_dir}/settings.json"
            fi
        elif [[ "$command" == "restore" ]]; then
            if [[ ! -f "$ext_file" ]]; then
                echo "Warning: ${ext_file} not found, skipping zed extensions restore." >&2
                continue
            fi

            echo "Restoring zed extensions from ${ext_file}..."
            if [[ -f "${live_user_dir}/settings.json" ]]; then
                _zed_ext_sync restore "${ext_file}" "${live_user_dir}/settings.json"
            elif [[ -f "${repo_user_dir}/settings.json" ]]; then
                _zed_ext_sync restore "${ext_file}" "${repo_user_dir}/settings.json"
            else
                echo "Warning: no Zed settings.json found to update auto_install_extensions." >&2
                continue
            fi
            # Keep repo settings.json in sync too (without copying per-machine keys).
            if [[ -f "${repo_user_dir}/settings.json" && -f "${live_user_dir}/settings.json" && ! "${repo_user_dir}/settings.json" -ef "${live_user_dir}/settings.json" ]]; then
                _zed_ext_sync restore "${ext_file}" "${repo_user_dir}/settings.json"
            fi
            echo "Zed will auto-install missing extensions on next launch."
        fi
        continue
    fi

    if ! command -v "${cli}" &>/dev/null; then
        echo "Warning: ${cli} CLI not found, skipping extensions ${command}." >&2
        continue
    fi

    if [[ "$command" == "backup" ]]; then
        mkdir -p "${repo_user_dir}"
        echo "Backing up $cli extensions to ${ext_file}..."
        "$cli" --list-extensions > "$ext_file"
        echo "Saved $(wc -l < "$ext_file" | tr -d ' ') extensions."

    elif [[ "$command" == "restore" ]]; then
        if [[ ! -f "$ext_file" ]]; then
            echo "Warning: ${ext_file} not found, skipping $cli restore."
            continue
        fi

        echo "Uninstalling all $cli extensions..."
        "$cli" --list-extensions | xargs -L 1 "$cli" --uninstall-extension || true

        echo "Installing $cli extensions from ${ext_file}..."
        cat "$ext_file" | xargs -L 1 "$cli" --install-extension

        echo "Restored $(wc -l < "$ext_file" | tr -d ' ') extensions for $cli."
    fi
done

echo "Done."
