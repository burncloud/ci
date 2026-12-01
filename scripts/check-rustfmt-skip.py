import runpy
import sys
from pathlib import Path


def helper():
    return runpy.run_path(str(Path(__file__).with_name("check-comments.py")))


def skip_attributes(tokens):
    index = 0
    total = len(tokens)
    while index < total:
        token = tokens[index]
        if token.kind == "punct" and token.text == "#":
            start = index
            cursor = index + 1
            if (
                cursor < total
                and tokens[cursor].kind == "punct"
                and tokens[cursor].text == "!"
            ):
                cursor += 1
            if (
                cursor < total
                and tokens[cursor].kind == "punct"
                and tokens[cursor].text == "["
            ):
                depth = 0
                previous = ""
                found = False
                while cursor < total:
                    current = tokens[cursor]
                    if current.kind == "punct" and current.text == "[":
                        depth += 1
                    elif current.kind == "punct" and current.text == "]":
                        depth -= 1
                        if depth == 0:
                            cursor += 1
                            break
                    elif current.kind == "ident":
                        if previous == "rustfmt" and current.text == "skip":
                            found = True
                        previous = current.text
                    elif current.kind not in {"line", "block", "outer_doc", "inner_doc"}:
                        previous = ""
                    cursor += 1
                if found:
                    yield tokens[start].start
                index = cursor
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
        for line in skip_attributes(tokenize(text)):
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
