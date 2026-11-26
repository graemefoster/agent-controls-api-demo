"""Read and update the repo's .env file (written by scripts/deploy.sh)."""
from pathlib import Path

ENV_FILE = Path(__file__).resolve().parent.parent / ".env"


def load() -> dict:
    if not ENV_FILE.exists():
        raise SystemExit("No .env found. Run ./scripts/deploy.sh first.")
    values = {}
    for line in ENV_FILE.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            values[key.strip()] = value.strip()
    return values


def save(key: str, value: str) -> None:
    lines = [l for l in ENV_FILE.read_text().splitlines() if not l.startswith(f"{key}=")]
    lines.append(f"{key}={value}")
    ENV_FILE.write_text("\n".join(lines) + "\n")
