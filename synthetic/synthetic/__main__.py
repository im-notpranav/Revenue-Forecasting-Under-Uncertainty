"""CLI entry point: `python -m synthetic generate|advance`. Implemented in P1.2."""

import sys


def main(argv: list[str]) -> int:
    print(f"synthetic {' '.join(argv)}: not implemented yet (ROADMAP P1.2)", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
