"""Print one UTF-8 page and a byte cursor within the caller's output budget."""

import argparse
import sys
from pathlib import Path


def page(data: bytes, start: int, limit: int) -> bytes:
    data.decode("utf-8")
    if not 0 <= start <= len(data) or (start < len(data) and data[start] & 0xC0 == 0x80):
        raise ValueError("start must be a UTF-8 boundary within the file")

    # Reserve the longest possible cursor before splitting, even on long lines (#818).
    capacity = limit - len(f"\nNEXT {len(data)}".encode())
    if capacity < 4:
        raise ValueError("budget must fit the cursor and one four-byte character")
    end = min(start + capacity, len(data))
    if end == len(data):
        return data[start:] + b"\nEND"
    while data[end] & 0xC0 == 0x80:
        end -= 1
    return data[start:end] + f"\nNEXT {end}".encode()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument("start", type=int, help="byte offset, initially 0")
    parser.add_argument("limit", type=int, help="maximum output bytes including cursor")
    args = parser.parse_args()
    try:
        result = page(args.file.read_bytes(), args.start, args.limit)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    sys.stdout.buffer.write(result)


if __name__ == "__main__":
    main()
