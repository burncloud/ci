import os
import re
import sys
import unicodedata
from pathlib import Path

SKIP_DIRS = {".git", "target", ".burncloud-ci", "vendor", "mutants.out"}
LICENSE_RE = re.compile(
    r"^//[ \t]*(?:SPDX-License-Identifier[ \t]*:[ \t]*\S.*|Copyright\b.*)$"
)
EXTERNAL_RE = re.compile(r"^// EXTERNAL: https://\S+$")
COMMENT_KINDS = {"line", "block", "outer_doc", "inner_doc"}
RUST_KEYWORDS = {
    "as", "async", "await", "break", "const", "continue", "crate", "dyn",
    "else", "enum", "extern", "false", "fn", "for", "if", "impl", "in",
    "let", "loop", "match", "mod", "move", "mut", "pub", "ref", "return",
    "self", "Self", "static", "struct", "super", "trait", "true", "type",
    "unsafe", "use", "where", "while",
    "abstract", "become", "box", "do", "final", "gen", "macro", "override",
    "priv", "try", "typeof", "unsized", "virtual", "yield",
}


class Token:
    __slots__ = ("kind", "start", "end", "text")

    def __init__(self, kind, start, end, text):
        self.kind = kind
        self.start = start
        self.end = end
        self.text = text


def is_xid_start(ch):
    if ch == "_" or ("A" <= ch <= "Z") or ("a" <= ch <= "z"):
        return True
    if ord(ch) < 128:
        return False
    return unicodedata.category(ch) in {"Lu", "Ll", "Lt", "Lm", "Lo", "Nl"}


def is_xid_continue(ch):
    if ch == "_" or ("A" <= ch <= "Z") or ("a" <= ch <= "z") or ("0" <= ch <= "9"):
        return True
    if ord(ch) < 128:
        return False
    return unicodedata.category(ch) in {
        "Lu",
        "Ll",
        "Lt",
        "Lm",
        "Lo",
        "Nl",
        "Mn",
        "Mc",
        "Nd",
        "Pc",
    }


def skip_ident(src, index):
    if index >= len(src) or not is_xid_start(src[index]):
        return index
    index += 1
    while index < len(src) and is_xid_continue(src[index]):
        index += 1
    return index


def skip_suffix(src, index):
    return skip_ident(src, index)


def skip_cooked(src, index, line):
    index += 1
    limit = len(src)
    while index < limit:
        ch = src[index]
        if ch == '"':
            return index + 1, line
        if ch == "\\" and index + 1 < limit and src[index + 1] in {'\\', '"'}:
            index += 2
            continue
        if ch == "\n":
            line += 1
        index += 1
    return limit, line


def skip_raw(src, index, line):
    cursor = index + 1
    hashes = 0
    limit = len(src)
    while cursor < limit and src[cursor] == "#":
        hashes += 1
        cursor += 1
    if cursor >= limit or src[cursor] != '"':
        return None
    cursor += 1
    closer = '"' + ("#" * hashes)
    while cursor < limit:
        if src.startswith(closer, cursor):
            return cursor + len(closer), line
        if src[cursor] == "\n":
            line += 1
        cursor += 1
    return limit, line


def skip_char(src, index, line):
    cursor = index + 1
    limit = len(src)
    if cursor >= limit:
        return limit, line
    if src[cursor] != "\\" and cursor + 1 < limit and src[cursor + 1] == "'":
        return cursor + 2, line
    while cursor < limit:
        ch = src[cursor]
        if ch == "'":
            return cursor + 1, line
        if ch == "\\" and cursor + 1 < limit and src[cursor + 1] != "\n":
            cursor += 2
            continue
        if ch == "/" and cursor + 1 < limit and src[cursor + 1] == "/":
            ahead = cursor
            closed = False
            while ahead < limit and src[ahead] != "\n":
                if src[ahead] == "'":
                    closed = True
                    break
                ahead += 1
            if not closed:
                return cursor, line
        if ch == "\n":
            if cursor + 1 < limit and src[cursor + 1] == "'":
                line += 1
                cursor += 1
                continue
            return cursor, line
        cursor += 1
    return limit, line


def skip_lifetime_or_char(src, index, line):
    cursor = index + 1
    limit = len(src)
    if cursor >= limit:
        return limit, line
    first = src[cursor]
    second = src[cursor + 1] if cursor + 1 < limit else ""
    if second != "'" and (is_xid_start(first) or ("0" <= first <= "9")):
        if first == "r" and second == "#" and cursor + 2 < limit and is_xid_start(src[cursor + 2]):
            return skip_suffix(src, cursor + 3), line
        end = skip_ident(src, cursor)
        if end < limit and src[end] == "'":
            return skip_suffix(src, end + 1), line
        return end, line
    end, line = skip_char(src, index, line)
    return skip_suffix(src, end), line


def tokenize(src, extra_punct=""):
    tokens = []
    index = 0
    line = 1
    limit = len(src)
    punct = "#![]{}()<>=," + extra_punct
    while index < limit:
        ch = src[index]
        if ch == "\n":
            line += 1
            index += 1
            continue
        if ch in " \t\r":
            index += 1
            continue
        if ch == "/" and index + 1 < limit and src[index + 1] == "/":
            third = src[index + 2] if index + 2 < limit else ""
            fourth = src[index + 3] if index + 3 < limit else ""
            if third == "!":
                kind = "inner_doc"
            elif third == "/" and fourth != "/":
                kind = "outer_doc"
            else:
                kind = "line"
            end = index + 2
            while end < limit and src[end] != "\n":
                end += 1
            text = src[index:end]
            if text.endswith("\r"):
                text = text[:-1]
            tokens.append(Token(kind, line, line, text))
            index = end
            continue
        if ch == "/" and index + 1 < limit and src[index + 1] == "*":
            start_line = line
            cursor = index + 2
            depth = 1
            while cursor < limit:
                if src[cursor] == "\n":
                    line += 1
                    cursor += 1
                    continue
                if src[cursor] == "/" and cursor + 1 < limit and src[cursor + 1] == "*":
                    depth += 1
                    cursor += 2
                    continue
                if src[cursor] == "*" and cursor + 1 < limit and src[cursor + 1] == "/":
                    depth -= 1
                    cursor += 2
                    if depth == 0:
                        break
                    continue
                cursor += 1
            tokens.append(Token("block", start_line, line, src[index:cursor]))
            index = cursor
            continue
        if ch == '"':
            index, line = skip_cooked(src, index, line)
            index = skip_suffix(src, index)
            continue
        if ch == "'":
            index, line = skip_lifetime_or_char(src, index, line)
            continue
        if ch in {"b", "c", "r"}:
            nxt = src[index + 1] if index + 1 < limit else ""
            nxt2 = src[index + 2] if index + 2 < limit else ""
            if ch == "r" and nxt == "#" and is_xid_start(nxt2):
                start = index
                index = skip_ident(src, index + 2)
                tokens.append(Token("ident", line, line, src[start:index]))
                continue
            if ch == "r" and nxt in {'"', "#"}:
                found = skip_raw(src, index, line)
                if found is not None:
                    index, line = found
                    index = skip_suffix(src, index)
                    continue
            if ch == "b" and nxt == "'":
                index, line = skip_lifetime_or_char(src, index + 1, line)
                continue
            if ch in {"b", "c"} and nxt == '"':
                index, line = skip_cooked(src, index + 1, line)
                index = skip_suffix(src, index)
                continue
            if ch in {"b", "c"} and nxt == "r" and nxt2 in {'"', "#"}:
                found = skip_raw(src, index + 1, line)
                if found is not None:
                    index, line = found
                    index = skip_suffix(src, index)
                    continue
            end = skip_ident(src, index)
            tokens.append(Token("ident", line, line, src[index:end]))
            index = end
            continue
        if is_xid_start(ch):
            end = skip_ident(src, index)
            tokens.append(Token("ident", line, line, src[index:end]))
            index = end
            continue
        if ch in punct:
            tokens.append(Token("punct", line, line, ch))
            index += 1
            continue
        index += 1
    return tokens


COMMENT_EXTRA_PUNCT = ":;$*+?"


def strip_raw(ident):
    if ident.startswith("r#") and len(ident) > 2:
        return ident[2:]
    return ident


def is_member_name(token):
    return token.kind == "ident" and token.text not in RUST_KEYWORDS


def skip_attr_solid(solid, index):
    if index + 1 >= len(solid) or solid[index].kind != "punct" or solid[index].text != "#":
        return index, False
    cursor = index + 1
    if solid[cursor].kind == "punct" and solid[cursor].text == "!":
        cursor += 1
    if cursor >= len(solid) or solid[cursor].kind != "punct" or solid[cursor].text != "[":
        return index, False
    start = cursor
    depth = 0
    while cursor < len(solid):
        tok = solid[cursor]
        if tok.kind == "punct" and tok.text == "[":
            depth += 1
        elif tok.kind == "punct" and tok.text == "]":
            depth -= 1
            if depth == 0:
                inner = solid[start + 1 : cursor]
                is_cfg_test = (
                    len(inner) == 4
                    and inner[0].kind == "ident"
                    and strip_raw(inner[0].text) == "cfg"
                    and inner[1].kind == "punct"
                    and inner[1].text == "("
                    and inner[2].kind == "ident"
                    and strip_raw(inner[2].text) == "test"
                    and inner[3].kind == "punct"
                    and inner[3].text == ")"
                )
                return cursor + 1, is_cfg_test
        cursor += 1
    return len(solid), False


def is_path_sep(solid, pos):
    return (
        pos + 1 < len(solid)
        and solid[pos].kind == "punct"
        and solid[pos].text == ":"
        and solid[pos + 1].kind == "punct"
        and solid[pos + 1].text == ":"
    )


def parse_use_tree(solid, pos, prefix, external):
    leaves = []
    total = len(solid)
    if pos >= total:
        return pos, leaves
    cur_prefix = list(prefix)
    cur_external = external
    if is_path_sep(solid, pos):
        cur_external = True
        pos += 2
    while pos < total:
        tok = solid[pos]
        if tok.kind == "punct" and tok.text == "*":
            leaves.append((tuple(cur_prefix), True, None, cur_external))
            return pos + 1, leaves
        if tok.kind == "punct" and tok.text == "{":
            pos += 1
            while pos < total:
                if solid[pos].kind == "punct" and solid[pos].text == "}":
                    return pos + 1, leaves
                if solid[pos].kind == "punct" and solid[pos].text == ",":
                    pos += 1
                    continue
                next_pos, sub_leaves = parse_use_tree(solid, pos, cur_prefix, cur_external)
                leaves.extend(sub_leaves)
                if next_pos <= pos:
                    pos += 1
                else:
                    pos = next_pos
                if pos < total and solid[pos].kind == "punct" and solid[pos].text == ",":
                    pos += 1
            return pos, leaves
        if tok.kind == "ident" and (tok.text in {"self", "super", "crate"} or tok.text not in RUST_KEYWORDS):
            cur_prefix.append(strip_raw(tok.text))
            pos += 1
            if is_path_sep(solid, pos):
                pos += 2
                continue
            alias = None
            if (
                pos + 1 < total
                and solid[pos].kind == "ident"
                and solid[pos].text == "as"
                and solid[pos + 1].kind == "ident"
            ):
                alias = strip_raw(solid[pos + 1].text)
                pos += 2
            leaves.append((tuple(cur_prefix), False, alias, cur_external))
            return pos, leaves
        break
    return pos, leaves


def resolve_use_leaf(mod_path, raw_path, is_glob, alias, external):
    if external or alias == "_":
        return None
    if raw_path and raw_path[0] == "crate":
        resolved = list(raw_path[1:])
    else:
        resolved = list(mod_path)
        for seg in raw_path:
            if seg == "self":
                continue
            if seg == "super":
                if not resolved:
                    return None
                resolved.pop()
            else:
                resolved.append(seg)
    if is_glob:
        return ("glob", mod_path, tuple(resolved))
    if not resolved:
        return None
    target_mod = tuple(resolved[:-1])
    target_name = resolved[-1]
    exported_name = alias if alias is not None else target_name
    return ("item", mod_path, target_mod, target_name, exported_name)


def collect_file_exports(tokens, file_mod_path, pub_mod_edges, all_mods, pub_uses):
    solid = [tok for tok in tokens if tok.kind not in COMMENT_KINDS]
    frames = [{"kind": "file", "mod_path": file_mod_path, "paren_depth": 0}]
    index = 0
    total = len(solid)
    pending_cfg_test = False
    while index < total:
        tok = solid[index]
        frame = frames[-1]
        if tok.kind == "punct" and tok.text == "#" and index + 1 < total and (
            solid[index + 1].text == "["
            or (solid[index + 1].text == "!" and index + 2 < total and solid[index + 2].text == "[")
        ):
            is_inner = solid[index + 1].text == "!"
            index, is_cfg_test = skip_attr_solid(solid, index)
            if not is_inner and is_cfg_test:
                pending_cfg_test = True
            continue
        if tok.kind == "punct" and tok.text in {"(", "["}:
            frame["paren_depth"] += 1
            pending_cfg_test = False
            index += 1
            continue
        if tok.kind == "punct" and tok.text in {")", "]"}:
            frame["paren_depth"] = max(0, frame["paren_depth"] - 1)
            pending_cfg_test = False
            index += 1
            continue
        if frame["kind"] in {"file", "mod"} and frame["paren_depth"] == 0:
            if (
                tok.kind == "ident"
                and tok.text == "pub"
                and index + 1 < total
                and solid[index + 1].kind == "ident"
                and solid[index + 1].text == "use"
            ):
                skip_cfg_test = pending_cfg_test
                pending_cfg_test = False
                end_pos, leaves = parse_use_tree(solid, index + 2, [], False)
                if not skip_cfg_test:
                    for raw_path, is_glob, alias, external in leaves:
                        resolved = resolve_use_leaf(
                            frame["mod_path"], raw_path, is_glob, alias, external
                        )
                        if resolved is not None:
                            pub_uses.append(resolved)
                index = end_pos
                if index < total and solid[index].kind == "punct" and solid[index].text == ";":
                    index += 1
                continue
            if (
                tok.kind == "ident"
                and tok.text == "mod"
                and (index == 0 or solid[index - 1].kind != "punct" or solid[index - 1].text != ":")
                and index + 1 < total
                and is_member_name(solid[index + 1])
            ):
                is_bare_pub = (
                    index > 0
                    and solid[index - 1].kind == "ident"
                    and solid[index - 1].text == "pub"
                )
                skip_cfg_test = pending_cfg_test
                pending_cfg_test = False
                child_name = strip_raw(solid[index + 1].text)
                child_mod = frame["mod_path"] + (child_name,)
                if not skip_cfg_test:
                    all_mods.add(child_mod)
                    if is_bare_pub:
                        pub_mod_edges.add((frame["mod_path"], child_name))
                after = index + 2
                if after < total and solid[after].kind == "punct" and solid[after].text == "{":
                    frames.append(
                        {
                            "kind": "block" if skip_cfg_test else "mod",
                            "mod_path": child_mod,
                            "paren_depth": 0,
                        }
                    )
                    index = after + 1
                    continue
                if after < total and solid[after].kind == "punct" and solid[after].text == ";":
                    index = after + 1
                    continue
        if tok.kind == "punct" and tok.text == "{":
            pending_cfg_test = False
            frames.append({"kind": "block", "mod_path": frame["mod_path"], "paren_depth": 0})
            index += 1
            continue
        if tok.kind == "punct" and tok.text == "}":
            pending_cfg_test = False
            if len(frames) > 1:
                frames.pop()
            index += 1
            continue
        if not (tok.kind == "ident" and tok.text == "pub"):
            pending_cfg_test = False
        index += 1


def compute_crate_exports(file_tokens_list):
    pub_mod_edges = set()
    all_mods = set()
    pub_uses = []
    for tokens, file_mod_path in file_tokens_list:
        collect_file_exports(tokens, file_mod_path, pub_mod_edges, all_mods, pub_uses)
    public_mods = {()}
    exported_items = set()
    exported_globs = set()
    changed = True
    while changed:
        changed = False
        for parent_mod, child_name in pub_mod_edges:
            if parent_mod in public_mods:
                child_mod = parent_mod + (child_name,)
                if child_mod not in public_mods:
                    public_mods.add(child_mod)
                    changed = True
        for mod_path in all_mods:
            if mod_path and mod_path not in public_mods:
                parent_mod, child_name = mod_path[:-1], mod_path[-1]
                if (parent_mod, child_name) in exported_items or parent_mod in exported_globs:
                    public_mods.add(mod_path)
                    changed = True
        for entry in pub_uses:
            if entry[0] == "glob":
                _, src_mod, target_mod = entry
                if src_mod in public_mods or src_mod in exported_globs:
                    if target_mod not in exported_globs:
                        exported_globs.add(target_mod)
                        changed = True
            else:
                _, src_mod, target_mod, target_name, exported_name = entry
                src_is_exposed = (
                    src_mod in public_mods
                    or src_mod in exported_globs
                    or (src_mod, exported_name) in exported_items
                )
                if src_is_exposed and (target_mod, target_name) not in exported_items:
                    exported_items.add((target_mod, target_name))
                    changed = True
    return public_mods, exported_items, exported_globs


def locate_crate(root, path):
    path = path.resolve()
    parent = path.parent
    cur = parent
    while True:
        if cur.name == "src" and ((cur / "lib.rs").is_file() or (cur / "main.rs").is_file()):
            if path.name == "main.rs" and (cur / "lib.rs").is_file() and path.parent == cur:
                return path, ()
            return cur, file_mod_path_in_crate(cur, path)
        if cur == root or root not in cur.parents:
            break
        cur = cur.parent
    cur = parent
    while True:
        if (
            cur.name not in {"tests", "examples", "benches", "bin"}
            and not ((cur / "src" / "lib.rs").is_file() or (cur / "src" / "main.rs").is_file())
            and ((cur / "lib.rs").is_file() or (cur / "main.rs").is_file())
        ):
            if path.name == "main.rs" and (cur / "lib.rs").is_file() and path.parent == cur:
                return path, ()
            return cur, file_mod_path_in_crate(cur, path)
        if cur == root or root not in cur.parents:
            break
        cur = cur.parent
    return path, ()


def file_mod_path_in_crate(crate_root, path):
    rel_parts = path.relative_to(crate_root).parts
    if rel_parts in {("lib.rs",), ("main.rs",)}:
        return ()
    if rel_parts[-1] == "mod.rs":
        return tuple(rel_parts[:-1])
    return tuple(rel_parts[:-1]) + (Path(rel_parts[-1]).stem,)


def is_license(text):
    return LICENSE_RE.match(text) is not None


def is_external(text):
    return EXTERNAL_RE.match(text) is not None


class FileChecker:
    def __init__(self, rel, tokens, file_mod_path=(), exports=None):
        self.rel = rel
        self.tokens = tokens
        self.errors = []
        if exports is None:
            self.public_mods, self.exported_items, self.exported_globs = compute_crate_exports(
                [(tokens, file_mod_path)]
            )
        else:
            self.public_mods, self.exported_items, self.exported_globs = exports
        self.frames = [
            {
                "kind": "file",
                "preamble": True,
                "exportable": True,
                "pub_trait": False,
                "pub_enum": False,
                "pub_enum_variant": False,
                "mod_path": file_mod_path,
                "macro_rules_outer": False,
                "in_macro_body": False,
                "paren_stack": [],
                "rep_ends": set(),
            }
        ]

    def error(self, line, message):
        self.errors.append((self.rel, line, message))

    def is_reexported(self, mod_path, name):
        return (mod_path, name) in self.exported_items or mod_path in self.exported_globs

    def prev_solid(self, index):
        cursor = index - 1
        while cursor >= 0 and self.tokens[cursor].kind in COMMENT_KINDS:
            cursor -= 1
        return cursor

    def next_solid(self, index):
        cursor = index + 1
        while cursor < len(self.tokens) and self.tokens[cursor].kind in COMMENT_KINDS:
            cursor += 1
        return cursor

    def item_keyword(self, brace):
        cursor = brace - 1
        while cursor >= 0 and brace - cursor <= 80:
            token = self.tokens[cursor]
            if token.text in {"{", "}", ";"}:
                return -1
            if token.kind == "ident" and token.text in {
                "struct",
                "enum",
                "union",
                "mod",
                "trait",
                "impl",
                "fn",
            }:
                return cursor
            cursor -= 1
        return -1

    def bare_pub_item(self, keyword):
        cursor = self.prev_solid(keyword)
        if cursor >= 0 and self.tokens[cursor].kind == "ident" and self.tokens[cursor].text == "unsafe":
            cursor = self.prev_solid(cursor)
        if cursor < 0 or self.tokens[cursor].text != "pub" or self.tokens[cursor].kind != "ident":
            return False
        nxt = self.next_solid(cursor)
        return nxt >= len(self.tokens) or self.tokens[nxt].text != "("

    def item_name_after_keyword(self, keyword):
        nxt = self.next_solid(keyword)
        if nxt < len(self.tokens) and self.is_member_ident(self.tokens[nxt]):
            return strip_raw(self.tokens[nxt].text)
        return None

    def pub_item_name(self, pub_index):
        cursor = self.next_solid(pub_index)
        total = len(self.tokens)
        while cursor < total:
            tok = self.tokens[cursor]
            if tok.kind != "ident":
                return None
            if tok.text in {"unsafe", "async", "default", "extern"}:
                cursor = self.next_solid(cursor)
                continue
            if tok.text == "const":
                nxt = self.next_solid(cursor)
                if nxt < total and self.tokens[nxt].kind == "ident" and self.tokens[nxt].text in {"fn", "unsafe", "extern"}:
                    cursor = nxt
                    continue
                if nxt < total and self.is_member_ident(self.tokens[nxt]):
                    return strip_raw(self.tokens[nxt].text)
                return None
            if tok.text == "static":
                nxt = self.next_solid(cursor)
                if nxt < total and self.tokens[nxt].kind == "ident" and self.tokens[nxt].text == "mut":
                    nxt = self.next_solid(nxt)
                if nxt < total and self.is_member_ident(self.tokens[nxt]):
                    return strip_raw(self.tokens[nxt].text)
                return None
            if tok.text in {"fn", "struct", "enum", "union", "trait", "type", "mod"}:
                nxt = self.next_solid(cursor)
                if nxt < total and self.is_member_ident(self.tokens[nxt]):
                    return strip_raw(self.tokens[nxt].text)
                return None
            return None
        return None

    def inherent_impl_is_reexported(self, keyword, brace, mod_path):
        cursor = self.next_solid(keyword)
        angle_depth = 0
        if cursor < brace and self.tokens[cursor].kind == "punct" and self.tokens[cursor].text == "<":
            while cursor < brace:
                tok = self.tokens[cursor]
                if tok.kind == "punct" and tok.text == "<":
                    angle_depth += 1
                elif tok.kind == "punct" and tok.text == ">":
                    angle_depth -= 1
                    if angle_depth == 0:
                        cursor = self.next_solid(cursor)
                        break
                cursor = self.next_solid(cursor)
        if cursor >= brace or not self.is_member_ident(self.tokens[cursor]):
            return False
        target_name = strip_raw(self.tokens[cursor].text)
        scan = self.next_solid(cursor)
        depth = 0
        while scan < brace:
            tok = self.tokens[scan]
            if tok.kind == "punct" and tok.text in {"<", "(", "["}:
                depth += 1
            elif tok.kind == "punct" and tok.text in {">", ")", "]"}:
                depth = max(0, depth - 1)
            elif depth == 0 and tok.kind == "ident" and tok.text == "for":
                return False
            elif depth == 0 and tok.kind == "punct" and tok.text == ":":
                return False
            scan = self.next_solid(scan)
        return self.is_reexported(mod_path, target_name)

    def is_macro_rules_opener(self, index):
        p1 = self.prev_solid(index)
        if p1 < 0 or not self.is_member_ident(self.tokens[p1]):
            return False
        p2 = self.prev_solid(p1)
        if p2 < 0 or self.tokens[p2].kind != "punct" or self.tokens[p2].text != "!":
            return False
        p3 = self.prev_solid(p2)
        return p3 >= 0 and self.tokens[p3].kind == "ident" and self.tokens[p3].text == "macro_rules"

    def at_macro_arm_transcriber(self, index):
        frame = self.frames[-1]
        in_outer = (
            (frame["macro_rules_outer"] and not frame["paren_stack"])
            or (bool(frame["paren_stack"]) and frame["paren_stack"][-1][0] == "macro_rules_outer")
        )
        if not in_outer:
            return False
        p1 = self.prev_solid(index)
        if p1 < 0 or self.tokens[p1].kind != "punct" or self.tokens[p1].text != ">":
            return False
        p2 = self.prev_solid(p1)
        return p2 >= 0 and self.tokens[p2].kind == "punct" and self.tokens[p2].text == "="

    def matching_rep_end(self, open_idx):
        depth = 0
        cursor = open_idx
        total = len(self.tokens)
        while cursor < total:
            tok = self.tokens[cursor]
            if tok.kind == "punct" and tok.text == "(":
                depth += 1
            elif tok.kind == "punct" and tok.text == ")":
                depth -= 1
                if depth == 0:
                    nxt = self.next_solid(cursor)
                    if nxt < total and self.tokens[nxt].kind == "punct" and self.tokens[nxt].text in {"*", "+", "?"}:
                        return nxt
                    if (
                        nxt < total
                        and self.tokens[nxt].kind == "punct"
                        and self.tokens[nxt].text not in {"(", ")", "[", "]", "{", "}", "$"}
                    ):
                        nxt2 = self.next_solid(nxt)
                        if nxt2 < total and self.tokens[nxt2].kind == "punct" and self.tokens[nxt2].text in {"*", "+", "?"}:
                            return nxt2
                    return None
            cursor += 1
        return None

    def enum_macro_rep_end(self, open_idx):
        frame = self.frames[-1]
        if not (frame["in_macro_body"] and (frame["pub_enum"] or frame["pub_enum_variant"])):
            return None
        if not all(kind == "rep" for kind, _ in frame["paren_stack"]):
            return None
        dollar = self.prev_solid(open_idx)
        if dollar < 0 or self.tokens[dollar].kind != "punct" or self.tokens[dollar].text != "$":
            return None
        if not self.starts_brace_entry(dollar):
            return None
        return self.matching_rep_end(open_idx)

    def is_attr(self, index):
        token = self.tokens[index]
        if token.kind != "punct" or token.text != "#":
            return False
        if index + 1 >= len(self.tokens):
            return False
        nxt = self.tokens[index + 1]
        if nxt.kind == "punct" and nxt.text == "[":
            return True
        if nxt.kind == "punct" and nxt.text == "!" and index + 2 < len(self.tokens):
            third = self.tokens[index + 2]
            return third.kind == "punct" and third.text == "["
        return False

    def is_inner_attr(self, index):
        if index + 2 >= len(self.tokens):
            return False
        first, second, third = (
            self.tokens[index],
            self.tokens[index + 1],
            self.tokens[index + 2],
        )
        return (
            first.text == "#"
            and second.text == "!"
            and third.text == "["
        )

    def note_attr_comment(self, token):
        if token.kind == "line" and is_external(token.text):
            return
        self.error(token.start, "不允许的注释")

    def consume_attr(self, index, report):
        end_line = self.tokens[index].end
        if self.is_inner_attr(index):
            index += 2
        else:
            index += 1
        if index >= len(self.tokens) or self.tokens[index].text != "[":
            return index, end_line, False
        depth = 0
        prev_ident = ""
        is_doc = False
        while index < len(self.tokens):
            token = self.tokens[index]
            end_line = token.end
            if token.text == "[":
                depth += 1
                prev_ident = ""
                index += 1
                continue
            if token.text == "]":
                depth -= 1
                prev_ident = ""
                index += 1
                if depth == 0:
                    return index, end_line, is_doc
                continue
            if token.kind == "ident":
                prev_ident = token.text
            elif token.text == "=" and prev_ident == "doc":
                is_doc = True
                prev_ident = ""
            elif token.kind in COMMENT_KINDS:
                if report:
                    self.note_attr_comment(token)
                prev_ident = ""
            else:
                prev_ident = ""
            index += 1
        return index, end_line, is_doc

    def attr_is_doc(self, index):
        _index, _end_line, is_doc = self.consume_attr(index, False)
        return is_doc

    def is_trait_member(self, index):
        token = self.tokens[index]
        if token.kind != "ident":
            return False
        if token.text in {"fn", "type", "const"}:
            return True
        if token.text not in {"unsafe", "async"}:
            return False
        nxt = self.next_solid(index)
        if nxt >= len(self.tokens) or self.tokens[nxt].kind != "ident":
            return False
        if self.tokens[nxt].text == "fn":
            return True
        if self.tokens[nxt].text not in {"unsafe", "async"}:
            return False
        third = self.next_solid(nxt)
        return (
            third < len(self.tokens)
            and self.tokens[third].kind == "ident"
            and self.tokens[third].text == "fn"
        )

    def is_member_ident(self, token):
        return token.kind == "ident" and token.text not in RUST_KEYWORDS

    def prev_before_attrs(self, index):
        cursor = self.prev_solid(index)
        while cursor >= 0 and self.tokens[cursor].kind == "punct" and self.tokens[cursor].text == "]":
            depth = 0
            scan = cursor
            while scan >= 0:
                tok = self.tokens[scan]
                if tok.kind == "punct" and tok.text == "]":
                    depth += 1
                elif tok.kind == "punct" and tok.text == "[":
                    depth -= 1
                    if depth == 0:
                        break
                scan -= 1
            if scan < 0:
                break
            before = self.prev_solid(scan)
            if before >= 0 and self.tokens[before].kind == "punct" and self.tokens[before].text == "#":
                cursor = self.prev_solid(before)
                continue
            if before >= 0 and self.tokens[before].kind == "punct" and self.tokens[before].text == "!":
                hash_idx = self.prev_solid(before)
                if hash_idx >= 0 and self.tokens[hash_idx].kind == "punct" and self.tokens[hash_idx].text == "#":
                    cursor = self.prev_solid(hash_idx)
                    continue
            break
        return cursor

    def is_enum_member_target(self, index):
        token = self.tokens[index]
        if self.is_member_ident(token):
            return True
        frame = self.frames[-1]
        if frame["in_macro_body"] and token.kind == "punct" and token.text == "$":
            nxt = self.next_solid(index)
            return nxt < len(self.tokens) and self.is_member_ident(self.tokens[nxt])
        return False

    def starts_brace_entry(self, index):
        frame = self.frames[-1]
        prev = self.prev_before_attrs(index)
        if prev < 0:
            return False
        tok = self.tokens[prev]
        if tok.kind == "punct" and tok.text in {"{", ","}:
            return True
        if frame["in_macro_body"] and (frame["pub_enum"] or frame["pub_enum_variant"]):
            if prev in frame["rep_ends"]:
                return True
            if frame["paren_stack"] and frame["paren_stack"][-1] == ("rep", prev):
                return True
        return False

    def docs_are_public(self, doc_start, index, prev_end):
        if index >= len(self.tokens):
            return False
        token = self.tokens[index]
        if token.start > prev_end + 1:
            return False
        frame = self.frames[-1]
        if token.kind == "ident" and token.text == "pub":
            nxt = self.next_solid(index)
            if nxt < len(self.tokens) and self.tokens[nxt].text == "(":
                return False
            if frame["exportable"]:
                return True
            if frame["kind"] in {"file", "mod"}:
                name = self.pub_item_name(index)
                if name is not None and self.is_reexported(frame["mod_path"], name):
                    return True
            return False
        if not frame["exportable"]:
            return False
        if frame["pub_trait"]:
            return self.is_trait_member(index)
        if frame["pub_enum"] or frame["pub_enum_variant"]:
            if not frame["paren_stack"]:
                return self.is_enum_member_target(index) and self.starts_brace_entry(doc_start)
            if frame["in_macro_body"] and all(kind == "rep" for kind, _ in frame["paren_stack"]):
                return self.is_enum_member_target(index) and self.starts_brace_entry(doc_start)
        return False

    def take_docs(self, index):
        doc_start = index
        pieces = []
        prev_end = None
        while index < len(self.tokens):
            token = self.tokens[index]
            if prev_end is not None and token.start > prev_end + 1:
                break
            if token.kind == "outer_doc":
                pieces.append(token.start)
                prev_end = token.end
                index += 1
                continue
            if self.is_attr(index) and not self.is_inner_attr(index):
                start_line = token.start
                index, prev_end, is_doc = self.consume_attr(index, True)
                if is_doc:
                    pieces.append(start_line)
                continue
            break
        if pieces and prev_end is not None and not self.docs_are_public(doc_start, index, prev_end):
            for line in pieces:
                self.error(line, "文档注释必须紧挨公开 API")
        return index

    def walk(self):
        index = 0
        total = len(self.tokens)
        while index < total and self.tokens[index].kind == "line" and is_license(self.tokens[index].text):
            index += 1
        while index < total:
            token = self.tokens[index]
            frame = self.frames[-1]
            if token.kind == "inner_doc":
                if not (frame["preamble"] and frame["kind"] in {"file", "mod"}):
                    self.error(token.start, "模块文档必须在文件或模块开头")
                index += 1
                continue
            if token.kind == "outer_doc":
                frame["preamble"] = False
                index = self.take_docs(index)
                continue
            if token.kind == "line" and is_external(token.text):
                index += 1
                continue
            if token.kind in {"line", "block"}:
                self.error(token.start, "不允许的注释")
                frame["preamble"] = False
                index += 1
                continue
            if self.is_inner_attr(index):
                start_line = token.start
                index, _end_line, is_doc = self.consume_attr(index, True)
                if is_doc and not (frame["preamble"] and frame["kind"] in {"file", "mod"}):
                    self.error(start_line, "模块文档必须在文件或模块开头")
                continue
            if self.is_attr(index):
                if self.attr_is_doc(index):
                    frame["preamble"] = False
                    index = self.take_docs(index)
                    continue
                frame["preamble"] = False
                index, _end_line, _is_doc = self.consume_attr(index, True)
                continue
            if token.text in {"(", "["}:
                if self.is_macro_rules_opener(index):
                    frame["paren_stack"].append(("macro_rules_outer", index))
                elif self.at_macro_arm_transcriber(index):
                    frame["paren_stack"].append(("macro_body", index))
                elif token.text == "(":
                    rep_end = self.enum_macro_rep_end(index)
                    if rep_end is not None:
                        frame["paren_stack"].append(("rep", index))
                        frame["rep_ends"].add(rep_end)
                    else:
                        frame["paren_stack"].append(("plain", index))
                else:
                    frame["paren_stack"].append(("plain", index))
                frame["preamble"] = False
                index += 1
                continue
            if token.text in {")", "]"}:
                if frame["paren_stack"]:
                    frame["paren_stack"].pop()
                frame["preamble"] = False
                index += 1
                continue
            if token.text == "{":
                is_macro_outer = self.is_macro_rules_opener(index)
                is_transcriber = self.at_macro_arm_transcriber(index)
                in_macro_body = (
                    frame["in_macro_body"]
                    or is_transcriber
                    or (bool(frame["paren_stack"]) and frame["paren_stack"][-1][0] == "macro_body")
                )
                kind = "block"
                exportable = frame["exportable"]
                pub_trait = False
                pub_enum = False
                pub_enum_variant = False
                mod_path = frame["mod_path"]
                if not is_macro_outer and not is_transcriber:
                    keyword = self.item_keyword(index)
                    if frame["pub_enum"]:
                        prev = self.prev_solid(index)
                        variant_start = prev
                        if frame["in_macro_body"] and prev >= 0 and self.is_member_ident(self.tokens[prev]):
                            before_prev = self.prev_solid(prev)
                            if (
                                before_prev >= 0
                                and self.tokens[before_prev].kind == "punct"
                                and self.tokens[before_prev].text == "$"
                            ):
                                variant_start = before_prev
                        if (
                            all(k == "rep" for k, _ in frame["paren_stack"])
                            and prev >= 0
                            and self.is_member_ident(self.tokens[prev])
                            and self.starts_brace_entry(variant_start)
                        ):
                            pub_enum_variant = True
                        else:
                            exportable = False
                    elif frame["pub_enum_variant"]:
                        exportable = False
                    elif keyword >= 0:
                        word = self.tokens[keyword].text
                        if word == "mod":
                            kind = "mod"
                            child_name = self.item_name_after_keyword(keyword)
                            if child_name is not None:
                                mod_path = frame["mod_path"] + (child_name,)
                            bare_pub = self.bare_pub_item(keyword)
                            exportable = (
                                (frame["exportable"] and bare_pub)
                                or (
                                    frame["kind"] in {"file", "mod"}
                                    and bare_pub
                                    and child_name is not None
                                    and self.is_reexported(frame["mod_path"], child_name)
                                )
                                or (frame["kind"] in {"file", "mod"} and mod_path in self.public_mods)
                            )
                        elif word in {"struct", "enum", "union", "trait"}:
                            bare_pub = self.bare_pub_item(keyword)
                            item_name = self.item_name_after_keyword(keyword)
                            reexported = (
                                frame["kind"] in {"file", "mod"}
                                and bare_pub
                                and item_name is not None
                                and self.is_reexported(frame["mod_path"], item_name)
                            )
                            exportable = (frame["exportable"] and bare_pub) or reexported
                            pub_trait = word == "trait" and exportable
                            pub_enum = word == "enum" and exportable
                        elif word == "impl":
                            if (
                                not frame["exportable"]
                                and frame["kind"] in {"file", "mod"}
                                and self.inherent_impl_is_reexported(keyword, index, frame["mod_path"])
                            ):
                                exportable = True
                self.frames.append(
                    {
                        "kind": kind,
                        "preamble": kind == "mod",
                        "exportable": exportable,
                        "pub_trait": pub_trait,
                        "pub_enum": pub_enum,
                        "pub_enum_variant": pub_enum_variant,
                        "mod_path": mod_path,
                        "macro_rules_outer": is_macro_outer,
                        "in_macro_body": in_macro_body,
                        "paren_stack": [],
                        "rep_ends": set(),
                    }
                )
                index += 1
                continue
            if token.text == "}":
                if len(self.frames) > 1:
                    self.frames.pop()
                index += 1
                continue
            frame["preamble"] = False
            index += 1
        return self.errors


def check_source(rel, text, file_mod_path=(), exports=None):
    if text.startswith("\ufeff"):
        text = text[1:]
    return FileChecker(
        rel, tokenize(text, COMMENT_EXTRA_PUNCT), file_mod_path=file_mod_path, exports=exports
    ).walk()


def rust_files(root):
    root = root.resolve()
    found = []
    for dirpath, dirnames, filenames in os.walk(root):
        if Path(dirpath).resolve() == root:
            dirnames[:] = [name for name in dirnames if name not in SKIP_DIRS]
        for name in filenames:
            if name.endswith(".rs"):
                found.append(Path(dirpath) / name)
    found.sort()
    return found


def main(argv):
    if len(argv) != 2:
        print("usage: check-comments.py ROOT", file=sys.stderr)
        return 2
    root = Path(argv[1])
    if not root.is_dir():
        print(f"comments: 目录不存在: {root}", file=sys.stderr)
        return 1
    root = root.resolve()
    errors = []
    files = rust_files(root)
    parsed = []
    crates = {}
    for path in files:
        rel = path.resolve().relative_to(root).as_posix()
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeError:
            errors.append((rel, 1, "不是 UTF-8"))
            continue
        if text.startswith("\ufeff"):
            text = text[1:]
        tokens = tokenize(text, COMMENT_EXTRA_PUNCT)
        crate_root, file_mod_path = locate_crate(root, path)
        parsed.append((rel, tokens, crate_root, file_mod_path))
        crates.setdefault(crate_root, []).append((tokens, file_mod_path))
    crate_exports = {
        crate_root: compute_crate_exports(items) for crate_root, items in crates.items()
    }
    for rel, tokens, crate_root, file_mod_path in parsed:
        errors.extend(
            FileChecker(
                rel,
                tokens,
                file_mod_path=file_mod_path,
                exports=crate_exports[crate_root],
            ).walk()
        )
    if errors:
        errors.sort()
        for rel, line, message in errors:
            print(f"{rel}:{line}: {message}")
        print(f"comments: {len(errors)} 处不允许的注释。", file=sys.stderr)
        return 1
    print(f"comments: 已检查 {len(files)} 个 Rust 文件。")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
