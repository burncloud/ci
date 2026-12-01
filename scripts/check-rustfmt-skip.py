import runpy
import sys
from pathlib import Path

COMMENT_KINDS = {"line", "block", "outer_doc", "inner_doc"}
PATH_SEPARATOR = "__burncloud_ci_path_separator__"


def helper():
    return runpy.run_path(str(Path(__file__).with_name("check-comments.py")))


def same(token, text):
    value = token.text[2:] if token.text.startswith("r#") and len(token.text) > 2 else token.text
    return value == text


def mark_separators(src):
    return src.replace("::", f" {PATH_SEPARATOR} ")


def cfg_part_is_skip(tokens, start, end):
    if end - start == 1 and same(tokens[start], "rustfmt_skip"):
        return True
    return meta_is_skip(tokens, start, end)


def meta_is_skip(tokens, start, end):
    if end - start == 3:
        return same(tokens[start], "rustfmt") and same(tokens[start + 1], PATH_SEPARATOR) and same(tokens[start + 2], "skip")
    if not (end - start >= 3 and same(tokens[start], "cfg_attr") and same(tokens[start + 1], "(") and same(tokens[end - 1], ")")):
        return False
    depth = 0
    part = start + 2
    first = False
    for pos in range(start + 2, end - 1):
        token = tokens[pos]
        if token.kind == "punct" and token.text in "([{":
            depth += 1
        elif token.kind == "punct" and token.text in ")]}":
            depth -= 1
        elif token.kind == "punct" and token.text == "," and depth == 0:
            if first and cfg_part_is_skip(tokens, part, pos):
                return True
            part = pos + 1
            first = True
    return first and cfg_part_is_skip(tokens, part, end - 1)


def skip_attributes(tokens):
    tokens = [token for token in tokens if token.kind not in COMMENT_KINDS]
    index = 0
    total = len(tokens)
    while index < total:
        if same(tokens[index], "#"):
            cursor = index + 1
            if cursor < total and same(tokens[cursor], "!"):
                cursor += 1
            if cursor < total and same(tokens[cursor], "["):
                depth = 0
                end = cursor
                while end < total:
                    if same(tokens[end], "["):
                        depth += 1
                    elif same(tokens[end], "]"):
                        depth -= 1
                        if depth == 0:
                            break
                    end += 1
                if end < total:
                    if meta_is_skip(tokens, cursor + 1, end):
                        yield tokens[index].start
                    index = end + 1
                    continue
        index += 1


def main(argv):
    if len(argv) != 2:
        print("usage: check-rustfmt-skip.py ROOT", file=sys.stderr)
        return 2
    root = Path(argv[1])
    if not root.is_dir():
        print(f"rustfmt-skip: 目录不存在: {root}", file=sys.stderr)
        return 1
    root = root.resolve()
    module = helper()
    tokenize = module["tokenize"]
    files = module["rust_files"](root)
    errors = []
    for path in files:
        rel = path.resolve().relative_to(root).as_posix()
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeError:
            errors.append((rel, 1, "不是 UTF-8"))
            continue
        for line in skip_attributes(tokenize(mark_separators(text))):
            errors.append((rel, line, "禁止使用 rustfmt::skip 属性"))
    if errors:
        errors.sort()
        for rel, line, message in errors:
            print(f"{rel}:{line}: {message}")
        print(
            f"rustfmt-skip: {len(errors)} 处禁止的 rustfmt::skip 属性。",
            file=sys.stderr,
        )
        return 1
    print(f"rustfmt-skip: 已检查 {len(files)} 个 Rust 文件。")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
