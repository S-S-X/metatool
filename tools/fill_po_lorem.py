#!/usr/bin/env python3
# fill_po_lorem.py
# Copyright (C) 2026 AbbyRead. CC0 v1.0.

"""Fill blank msgstr entries in .po files with lorem ipsum.

Intended for testing translation support with a placeholder "language".

Each word in the msgid is swapped for a lorem word of similar length and
case. Anything that carries meaning for the engine is copied verbatim:

  - Luanti translation escapes: @@  @1..@9  @=  @n  and @<newline>
  - Color escapes: ESC(c@#rrggbb), ESC(T@mod), ESC(E) etc.
  - Printf-style specifiers: %s  %d  %5.2f  %1$s
  - Backslash sequences and raw control characters (newline, tab)

After generation, the protected tokens of every result are compared with
those of its msgid; any mismatch aborts the write for that file.

Usage:
  fill_po_lorem.py LANG [PATH ...]    fill blanks in *.LANG.po under PATHs
  Options: --force, --dry-run, --check, --fix-header, --seed, --verbose
"""

import argparse
import hashlib
import os
import random
import re
import sys

LOREM_TEXT = """
lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor
incididunt ut labore et dolore magna aliqua enim ad minim veniam quis nostrud
exercitation ullamco laboris nisi aliquip ex ea commodo consequat duis aute
irure in reprehenderit voluptate velit esse cillum eu fugiat nulla pariatur
excepteur sint occaecat cupidatat non proident sunt culpa qui officia deserunt
mollit anim id est laborum at vero eos accusamus iusto odio dignissimos ducimus
blanditiis praesentium voluptatum deleniti atque corrupti quos dolores quas
molestias excepturi occaecati cupiditate provident similique mollitia animi
perspiciatis unde omnis iste natus error voluptatem accusantium doloremque
laudantium totam rem aperiam eaque ipsa quae ab illo inventore veritatis
quasi architecto beatae vitae dicta explicabo nemo ipsam quia voluptas
aspernatur aut odit fugit consequuntur magni dolores ratione sequi nesciunt
neque porro quisquam dolorem adipisci numquam eius modi tempora incidunt
magnam quaerat minima nostrum exercitationem ullam corporis suscipit
laboriosam aliquid commodi consequatur autem vel eum iure quam nihil
molestiae illum fugiat quo
"""

# Protected token patterns, tried in order at each position.
TOKEN_RE = re.compile(
    r"\x1b(?:\([^)]*\)|.)"                  # color/texture escapes
    r"|@(?:[@=n1-9]|\n)"                    # translation escapes
    r"|%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?[sdiufxXcq%]"  # printf specifiers
    r"|\\."                                 # backslash sequences
    r"|[\x00-\x1f\x7f]",                    # control chars (newline, tab, ...)
    re.DOTALL,
)
WORD_RE = re.compile(r"[^\W\d_]+")
STRAY_AT_RE = re.compile(r"@(?![@=n1-9\n])")

PO_UNESCAPE = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}
PO_ESCAPE = {"\n": "\\n", "\t": "\\t", "\r": "\\r", '"': '\\"', "\\": "\\\\"}
PO_ESCAPE_RE = re.compile(r'[\n\t\r"\\]')
PO_UNESCAPE_RE = re.compile(r"\\(.)", re.DOTALL)

WRAP_WIDTH = 76


class PoError(Exception):
    pass


def build_vocab():
    vocab = {}
    for w in sorted(set(LOREM_TEXT.split())):
        vocab.setdefault(len(w), []).append(w)
    return vocab


VOCAB = build_vocab()
VOCAB_LENS = sorted(VOCAB)


def po_decode(quoted):
    """Decode the inside of a PO quoted string."""
    def sub(m):
        c = m.group(1)
        if c not in PO_UNESCAPE:
            raise PoError("unsupported PO escape: \\" + c)
        return PO_UNESCAPE[c]
    return PO_UNESCAPE_RE.sub(sub, quoted)


def po_encode(text):
    return PO_ESCAPE_RE.sub(lambda m: PO_ESCAPE[m.group(0)], text)


def split_tokens(text):
    """Return list of (is_protected, chunk) covering the whole text."""
    out, pos = [], 0
    for m in TOKEN_RE.finditer(text):
        if m.start() > pos:
            out.append((False, text[pos:m.start()]))
        out.append((True, m.group(0)))
        pos = m.end()
    if pos < len(text):
        out.append((False, text[pos:]))
    return out


def protected_tokens(text):
    return [c for prot, c in split_tokens(text) if prot]


def match_case(src, word):
    if len(src) > 1 and src.isupper():
        return word.upper()
    if src[0].isupper():
        return word.capitalize()
    return word


def lorem_word(src, rng):
    n = len(src)
    best = min(VOCAB_LENS, key=lambda k: (abs(k - n), k))
    # Exact length if available, else nearest; pad/trim to hit length.
    word = rng.choice(VOCAB[best])
    if len(word) > n:
        word = word[:n]
    elif len(word) < n:
        word += rng.choice(VOCAB[VOCAB_LENS[-1]])[: n - len(word)]
    return match_case(src, word)


def lorem_for(text, rng):
    parts = []
    for prot, chunk in split_tokens(text):
        if prot:
            parts.append(chunk)
        else:
            parts.append(WORD_RE.sub(lambda m: lorem_word(m.group(0), rng), chunk))
    return "".join(parts)


def make_rng(seed, lang, ctxt, msgid):
    h = hashlib.sha256("\0".join((seed, lang, ctxt or "", msgid)).encode("utf-8"))
    return random.Random(h.digest())


def validate(msgid, result):
    if protected_tokens(msgid) != protected_tokens(result):
        raise PoError("protected tokens changed")
    stray = [(s, STRAY_AT_RE.search(s) is not None) for s in (msgid, result)]
    if stray[1][1] and not stray[0][1]:
        raise PoError("stray '@' introduced")
    try:
        result.encode("ascii")
    except UnicodeEncodeError:
        if not _is_ascii_except_protected(msgid, result):
            raise PoError("non-ASCII output")


def _is_ascii_except_protected(msgid, result):
    # Non-ASCII chars are allowed only if present in the msgid as non-letters.
    return all(c in msgid for c in result if ord(c) > 127)


def wrap_chunks(text):
    """Split decoded text into encoded PO lines (break after newlines/spaces)."""
    lines = []
    for seg in text.splitlines(keepends=True) or [""]:
        cur = ""
        for piece in re.findall(r"\S*\s*", seg):
            if cur and len(po_encode(cur + piece)) > WRAP_WIDTH:
                lines.append(cur)
                cur = ""
            cur += piece
        if cur:
            lines.append(cur)
    return [po_encode(x) for x in lines] or [""]


def format_field(keyword, text, eol):
    lines = wrap_chunks(text)
    if len(lines) == 1 and len(lines[0]) <= WRAP_WIDTH - len(keyword):
        return ['%s "%s"%s' % (keyword, lines[0], eol)]
    out = ['%s ""%s' % (keyword, eol)]
    out += ['"%s"%s' % (l, eol) for l in lines]
    return out


class Field:
    """One msgctxt/msgid/msgid_plural/msgstr[...] block spanning file lines."""

    def __init__(self, keyword, start):
        self.keyword = keyword
        self.start = start
        self.end = start + 1
        self.value = ""


FIELD_RE = re.compile(r'^(msgctxt|msgid_plural|msgid|msgstr(?:\[\d+\])?)\s+"(.*)"\s*$')
CONT_RE = re.compile(r'^"(.*)"\s*$')


def parse_entries(lines):
    """Parse lines into entries: dict keyword -> Field, plus flags."""
    entries, cur, last = [], None, None
    for i, raw in enumerate(lines):
        line = raw.rstrip("\r\n")
        if not line.strip():
            cur, last = None, None
            continue
        if line.startswith("#"):
            if cur is not None and any(k.startswith("msgstr") for k in cur["fields"]):
                cur = None
            if cur is None:
                cur = {"fields": {}, "fuzzy": False}
                entries.append(cur)
            if line.startswith("#,") and "fuzzy" in line:
                cur["fuzzy"] = True
            last = None
            continue
        m = FIELD_RE.match(line)
        if m:
            kw = m.group(1)
            if cur is None or (kw in ("msgid", "msgctxt") and kw in cur["fields"]) \
                    or (kw == "msgctxt" and "msgid" in cur["fields"]):
                cur = {"fields": {}, "fuzzy": False}
                entries.append(cur)
            f = Field(kw, i)
            f.value = po_decode(m.group(2))
            cur["fields"][kw] = f
            last = f
            continue
        m = CONT_RE.match(line)
        if m and last is not None:
            last.value += po_decode(m.group(1))
            last.end = i + 1
            continue
        raise PoError("line %d: cannot parse: %r" % (i + 1, line))
    return entries


def is_header(entry):
    f = entry["fields"]
    return "msgid" in f and f["msgid"].value == "" and "msgctxt" not in f


def fix_header(lines, lang, header):
    for i in range(header["fields"]["msgstr"].start, header["fields"]["msgstr"].end):
        s = lines[i]
        s = re.sub(r'("Language: )[^\\"]*', r"\g<1>" + lang, s)
        s = s.replace("charset=CHARSET", "charset=UTF-8")
        lines[i] = s


def process_file(path, lang, args, stats):
    with open(path, "rb") as fh:
        data = fh.read().decode("utf-8")
    lines = data.splitlines(keepends=True)
    eol = "\r\n" if lines and lines[0].endswith("\r\n") else "\n"
    entries = parse_entries(lines)

    edits = []  # (start, end, new_lines)
    problems = []
    for e in entries:
        f = e["fields"]
        if "msgid" not in f or is_header(e):
            continue
        ctxt = f["msgctxt"].value if "msgctxt" in f else None
        for kw in sorted(k for k in f if k.startswith("msgstr")):
            tgt = f[kw]
            src = f["msgid_plural"].value if (
                kw != "msgstr" and kw != "msgstr[0]" and "msgid_plural" in f
            ) else f["msgid"].value
            if args.check:
                if tgt.value and protected_tokens(src) != protected_tokens(tgt.value):
                    problems.append("%s:%d: token mismatch for %r" % (path, tgt.start + 1, src))
                continue
            if tgt.value and not args.force:
                stats["kept"] += 1
                continue
            rng = make_rng(args.seed, lang, ctxt, src)
            out = lorem_for(src, rng)
            try:
                validate(src, out)
            except PoError as err:
                raise PoError("%s:%d: %s for %r" % (path, tgt.start + 1, err, src))
            edits.append((tgt.start, tgt.end, format_field(kw, out, eol)))
            stats["filled"] += 1
            if args.verbose:
                print("  %r -> %r" % (src, out))

    if args.check:
        for p in problems:
            print(p)
        stats["problems"] += len(problems)
        return

    for start, end, new in sorted(edits, reverse=True):
        lines[start:end] = new
    if args.fix_header:
        for e in entries:
            if is_header(e) and "msgstr" in e["fields"]:
                # Header precedes all edits, so line indexes remain valid.
                fix_header(lines, lang, e)
                break

    result = "".join(lines)
    if result != data and not args.dry_run:
        with open(path, "wb") as fh:
            fh.write(result.encode("utf-8"))
    return


def find_po_files(paths, lang):
    suffix = "." + lang + ".po"
    for root in paths:
        if os.path.isfile(root):
            yield root
            continue
        for d, dirs, files in os.walk(root):
            dirs[:] = [x for x in dirs if x not in (".git", "node_modules")]
            for name in sorted(files):
                if name.endswith(suffix):
                    yield os.path.join(d, name)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("lang", help="language code, e.g. tok")
    ap.add_argument("paths", nargs="*", default=["."], help="files or dirs to scan")
    ap.add_argument("--force", action="store_true", help="overwrite non-blank msgstr too")
    ap.add_argument("--dry-run", action="store_true", help="do not write files")
    ap.add_argument("--check", action="store_true",
                    help="verify escapes of existing translations; no changes")
    ap.add_argument("--fix-header", action="store_true",
                    help="set Language and charset=UTF-8 in the header")
    ap.add_argument("--seed", default="", help="extra seed to vary output")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()

    stats = {"filled": 0, "kept": 0, "problems": 0}
    files = list(find_po_files(args.paths, args.lang))
    if not files:
        print("No *.%s.po files found" % args.lang, file=sys.stderr)
        return 1
    for path in files:
        before = dict(stats)
        try:
            process_file(path, args.lang, args, stats)
        except (PoError, UnicodeDecodeError) as err:
            print("ERROR %s: %s" % (path, err), file=sys.stderr)
            return 2
        if not args.check:
            print("%s: filled %d, kept %d" % (
                path, stats["filled"] - before["filled"], stats["kept"] - before["kept"]))
    if args.check:
        print("%d file(s) checked, %d problem(s)" % (len(files), stats["problems"]))
        return 1 if stats["problems"] else 0
    print("Total: filled %d, kept %d%s" % (
        stats["filled"], stats["kept"], " (dry run)" if args.dry_run else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
