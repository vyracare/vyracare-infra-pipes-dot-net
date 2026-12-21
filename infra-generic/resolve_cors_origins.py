from __future__ import annotations

import json
import sys


ORIGINS_BY_ENVIRONMENT = {
    "dev": [
        "https://dnhcnj7sdnfel.cloudfront.net",
        "https://localhost",
        "capacitor://localhost",
        "http://localhost:4200",
    ],
    "hml": [
        "https://d2ukbrzje889m2.cloudfront.net",
        "https://localhost",
        "capacitor://localhost",
    ],
    "prod": [
        "https://d13ugmrrfi5a31.cloudfront.net",
        "https://localhost",
        "capacitor://localhost",
    ],
}


def resolve_origins(environment: str) -> list[str]:
    try:
        return ORIGINS_BY_ENVIRONMENT[environment]
    except KeyError as exc:
        raise ValueError(f"Unsupported CORS environment: {environment}") from exc


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print("usage: resolve_cors_origins.py <dev|hml|prod>", file=sys.stderr)
        return 2
    try:
        origins = resolve_origins(argv[1])
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        return 2
    print(json.dumps(origins, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
