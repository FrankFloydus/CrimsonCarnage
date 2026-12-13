"""Read the Dread Origin planning table, validate updates and build an offline viewer."""
import argparse
from collections import Counter
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
from urllib.parse import quote, unquote, urlsplit
import webbrowser

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1]
SOURCE = HERE / "backlog.md"
OUTPUT = PROJECT.parent / "Dread Origin Board.html"
HEADERS = "ID Titolo Dominio Stato Priorità Origine Dipendenze Responsabile Avanzamento Verifica Riferimenti".split()
FIELDS = "id title domain state priority origin deps owner progress evidence refs".split()
STATES = "IDEA PROPOSED APPROVED READY IN_PROGRESS BLOCKED VERIFY DONE DEFERRED CANCELLED".split()
PRIORITIES = "Critical High Normal Low Unassigned".split()
ID = re.compile(r"DO-[0-9]{3,}")
LINK = re.compile(r"\[([^\]]+)\]\(([^)]+)\)")
EMPTY = {"", "-", "—", "–", "n/d", "tbd", "da verificare", "da eseguire", "todo", "pending"}


def parse(source):
    """The table owns state. Optional level-three headings hold only task detail."""
    rows, issues, details, numbers = {}, [], {}, {}
    current = None
    header = False
    in_table = False
    for index, line in enumerate(source.splitlines()):
        line = line.strip()
        if line.startswith("|"):
            cells = [part.strip() for part in re.split(r"(?<!\\)\|", line[1:-1] if line.endswith("|") else line[1:])]
            if cells == HEADERS:
                if header:
                    issues.append("Tabella ripetuta")
                header = in_table = True
                current = None
                continue
            if in_table and all(re.fullmatch(r":?-{2,}:?", cell) for cell in cells):
                continue
            if not in_table and not cells[0].startswith("DO-"):
                continue
            if not in_table or len(cells) != len(FIELDS):
                issues.append(f"Riga {index+1} fuori tabella o con colonne mancanti")
                continue
            row = dict(zip(FIELDS, cells))
            key = row["id"]
            if not ID.fullmatch(key) or key in rows:
                issues.append(f"Riga {index+1} con ID duplicato o non valido {key}")
                continue
            rows[key], numbers[key] = row, index
            row["deps"] = [] if row["deps"] in {"-", "—", "–", ""} else [
                dep.strip() for dep in row["deps"].split(",")]
        elif line:
            in_table = False
        heading = re.match(r"^### (DO-\d+)\b", line)
        if heading:
            current = heading[1]
            if current in details:
                issues.append(f"{current} ha due schede")
            details[current] = []
        elif re.match(r"^#{1,3} ", line):
            current = None
        elif current:
            details[current].append(line)
    if not header or not rows:
        issues.append("Manca la tabella delle attività o è vuota")
    for key in details.keys() - rows.keys():
        issues.append(f"Scheda senza riga {key}")
    for key, row in rows.items():
        row["details"] = "\n".join(details.get(key, [])).strip()
        if row["state"] not in STATES:
            issues.append(f"{key} stato sconosciuto {row['state']}")
        if row["priority"] not in PRIORITIES:
            issues.append(f"{key} priorità sconosciuta {row['priority']}")
        for field in ("title", "domain", "origin"):
            if row[field].casefold() in EMPTY:
                issues.append(f"{key} campo mancante {field}")
        if row["state"] == "DONE" and row["evidence"].strip(" .").casefold() in EMPTY:
            issues.append(f"{key} concluso senza evidenza")
        if row["state"] == "BLOCKED" and row["progress"].casefold() in EMPTY:
            issues.append(f"{key} manca la causa del blocco")
        if len(set(row["deps"])) != len(row["deps"]):
            issues.append(f"{key} dipendenze ripetute")
        for dep in row["deps"]:
            if dep not in rows:
                issues.append(f"{key} dipendenza inesistente {dep}")
            elif row["state"] in ("READY", "DONE") and rows[dep]["state"] != "DONE":
                issues.append(f"{key} in {row['state']} con prerequisito aperto {dep}")
    visited = set()

    def visit(key, path):
        if key in path:
            issues.append("Ciclo " + " → ".join(path[path.index(key):] + [key]))
        elif key not in visited:
            for dep in rows[key]["deps"]:
                if dep in rows:
                    visit(dep, path + [key])
            visited.add(key)
    for key in rows:
        visit(key, [])
    for _, dest in LINK.findall(source):
        if not reference(dest, require_file=False):
            issues.append(f"Riferimento non ammesso {dest}")
    if issues:
        raise ValueError("\n".join(issues))
    return rows, numbers


def next_item(rows):
    ready = [row for row in rows.values() if row["state"] == "READY"]
    return min(ready, key=lambda row: PRIORITIES.index(row["priority"]), default=None)


def reference(dest, *, require_file=True):
    """Only local project references, Codex threads and web links can be opened."""
    target = urlsplit(dest)
    if target.scheme in ("https", "http", "codex") and target.netloc:
        return dest
    if target.scheme or target.netloc:
        return ""
    file = (SOURCE.parent / unquote(target.path)).resolve() if target.path else SOURCE
    roots = [PROJECT, PROJECT.parent / "DreadEngine", PROJECT.parent / ".codex/dread-origin"]
    if not any(file.is_relative_to(r) for r in roots):
        return ""
    url = quote(file.relative_to(PROJECT.parent).as_posix(), safe="/")
    if target.fragment:
        url += "#" + quote(unquote(target.fragment))
    return url if not require_file or file.exists() else ""


def validate_links(source):
    """Report absent files only in checkouts installed alongside this board."""
    for dest in dict.fromkeys(dest for _, dest in LINK.findall(source)):
        url = reference(dest, require_file=False)
        if not url:
            raise ValueError(f"Riferimento non ammesso {dest}")
        if urlsplit(url).scheme:
            continue
        file = PROJECT.parent / unquote(urlsplit(url).path)
        sibling = PROJECT.parent / file.relative_to(PROJECT.parent).parts[0]
        if (sibling == PROJECT or sibling.is_dir()) and not file.exists():
            raise ValueError(f"Riferimento mancante {dest}")


def dashboard(source, rows):
    urls = {dest: reference(dest) for _, dest in LINK.findall(source)}
    payload = {"items": list(rows.values()), "next": (next_item(rows) or {}).get("id"),
               "version": hashlib.sha256(source.encode()).hexdigest()[:10],
               "links": urls, "source": reference("backlog.md"),
               "date": dt.datetime.now().strftime("%d.%m.%Y  ·  %H:%M")}
    template = (HERE / "dashboard.html").read_text(encoding="utf-8")
    if template.count("__BOARD_DATA__") != 1:
        raise ValueError("Modello della board non valido")
    return template.replace("__BOARD_DATA__", json.dumps(payload, ensure_ascii=False).replace("<", "\\u003c"))


def publish(path, text, previous=None):
    """Compare with the read revision before replacing a file on the same volume."""
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False, suffix=".tmp") as f:
        temp = Path(f.name)
        f.write(text.encode("utf-8"))
    try:
        if previous is not None and path.read_bytes() != previous:
            raise ValueError(f"{path.name} modificato in parallelo. Rileggi prima di aggiornare.")
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def edit_task(source, task, fields):
    rows, indices = parse(source)
    if task not in rows:
        raise ValueError(f"ID sconosciuto {task}")
    if fields.get("state") == "DONE" and rows[task]["state"] != "DONE" and not fields.get("evidence"):
        raise ValueError(f"{task} richiede la prova eseguita con --evidence")
    if fields.get("state") == "BLOCKED" and not fields.get("progress"):
        raise ValueError(f"{task} richiede la causa del blocco con --progress")
    lines = source.splitlines(keepends=True)
    index = indices[task]
    old = lines[index]
    cells = re.split(r"(?<!\\)\|", old.strip().strip("|"))
    for name, value in fields.items():
        if not value.strip() or "|" in value or "\n" in value or "\r" in value:
            raise ValueError(f"Campo non valido {name}. Usa '-' per svuotare un valore.")
        cells[FIELDS.index(name)] = " " + value.strip() + " "
    lines[index] = "|" + "|".join(cells) + "|" + old[len(old.rstrip("\r\n")):]
    updated = "".join(lines)
    return updated, parse(updated)[0]


def describe(row):
    return f"{row['id']}  {row['state']:<11} {row['priority']:<10} {row['domain']:<12} {row['title']}"


def main():
    parser = argparse.ArgumentParser(description="Dread Origin · lavori e verifiche")
    commands = parser.add_subparsers(dest="action")
    for name in ("next", "validate", "render", "open", "blocked", "summary"):
        commands.add_parser(name)
    query = commands.add_parser("list")
    query.add_argument("--domain")
    query.add_argument("--state", choices=STATES, type=str.upper)
    query.add_argument("--priority", choices=PRIORITIES)
    query.add_argument("--search")
    commands.add_parser("show").add_argument("id", type=str.upper)
    change = commands.add_parser("update", help="Aggiorna una riga esistente e ricrea la vista")
    change.add_argument("id", type=str.upper)
    change.add_argument("--state", choices=STATES, type=str.upper)
    change.add_argument("--priority", choices=PRIORITIES)
    for flag in ("owner", "progress", "evidence", "deps"):
        change.add_argument("--" + flag)
    parser.add_argument("--json", action="store_true", help="Output strutturato, prima del comando")
    args = parser.parse_args()
    original = SOURCE.read_bytes()
    source = original.decode("utf-8-sig")
    rows, _ = parse(source)

    def report(data, pretty):
        if sys.stdout is not None:
            print(json.dumps(data, ensure_ascii=False) if args.json else pretty)

    if args.action == "validate":
        validate_links(source)
        report({"ok": True, "count": len(rows)}, f"OK · {len(rows)} attività · stati, dipendenze e verifiche coerenti")
    elif args.action in ("open", "render", "update"):
        if args.action == "update":
            changes = {key: value for key, value in vars(args).items()
                       if key in FIELDS and key != "id" and value is not None}
            if not changes:
                parser.error("Specifica almeno un campo da aggiornare")
            source, rows = edit_task(source, args.id, changes)
            validate_links(source)
        page = dashboard(source, rows)
        if args.action == "update":
            publish(SOURCE, ("\ufeff" if original.startswith(b"\xef\xbb\xbf") else "") + source, original)
        publish(OUTPUT, page)
        report({"path": str(OUTPUT)}, str(OUTPUT))
        if args.action == "open":
            if os.name == "nt":
                os.startfile(str(OUTPUT))
            else:
                webbrowser.open(OUTPUT.as_uri())
    elif args.action in ("list", "blocked"):
        result = [row for row in rows.values() if row["state"] == "BLOCKED"] if args.action == "blocked" else [
            row for row in rows.values() if (not args.domain or args.domain.lower() == row["domain"].lower())
            and (not args.state or row["state"] == args.state) and (not args.priority or row["priority"] == args.priority)
            and (not args.search or args.search.casefold() in str(row).casefold())]
        report(result, "\n".join(describe(row) + (f" · {row['progress']}" if row["state"] == "BLOCKED" else "")
                                 for row in result) or "Nessuna attività corrispondente.")
    elif args.action == "show":
        if args.id not in rows:
            parser.error(f"ID sconosciuto {args.id}")
        row = rows[args.id]
        deps = [rows[dep] for dep in row["deps"]]
        text = [describe(row), f"Origine {row['origin']} · Responsabile {row['owner']}",
                row["progress"], "Verifica · " + row["evidence"], row["refs"], row["details"]]
        report({"task": row, "dependencies": deps}, "\n".join(filter(None, text + [describe(d) for d in deps])))
    else:
        task = next_item(rows)
        line = describe(task) if task else "Nessuna attività pronta."
        if args.action == "next":
            report(task, line)
        else:
            counts = Counter(row["state"] for row in rows.values())
            active = [row for row in rows.values() if row["state"] in {"IN_PROGRESS", "VERIFY", "BLOCKED"}]
            report({"counts": counts, "next": task, "active": active}, "\n".join(
                [f"Dread Origin · {len(rows)} attività", " · ".join(f"{s} {counts[s]}" for s in STATES if counts[s]),
                 "Prossima · " + line] + [describe(item) for item in active]))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as err:
        if sys.stderr is None and os.name == "nt":
            import ctypes
            ctypes.windll.user32.MessageBoxW(None, str(err), "Dread Origin · Board", 0x10)
        else:
            print(err, file=sys.stderr)
        sys.exit(1)
