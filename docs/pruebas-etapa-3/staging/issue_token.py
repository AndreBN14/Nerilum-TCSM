"""Emite un token ES256 local y lo guarda en un archivo (no lo imprime)."""

from __future__ import annotations

import argparse
from pathlib import Path

from jwks import DEFAULT_KID, load_or_create_key, sign_token, state_dir


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--sub", required=True)
    parser.add_argument("--kid", default=DEFAULT_KID)
    parser.add_argument("--issuer", default=None)
    parser.add_argument("--audience", default="authenticated")
    parser.add_argument("--expires-in", type=int, default=3600)
    parser.add_argument("--out", type=Path, default=None)
    args = parser.parse_args()

    token = sign_token(
        load_or_create_key(),
        args.sub,
        kid=args.kid,
        issuer=args.issuer,
        audience=args.audience,
        expires_in=args.expires_in,
    )
    out = args.out or (state_dir() / "token.txt")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(token, encoding="utf-8")
    print(out)


if __name__ == "__main__":
    main()
